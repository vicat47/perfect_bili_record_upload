from pathlib import Path
import obspython as S
import redis
from types import SimpleNamespace as _G
from ctypes import *
from ctypes.util import find_library
import json
import re


G = _G()
G.obsffi = CDLL("obs") # windows
# G.obsffi = CDLL(find_library("obs")) # Linux/Mac
G.obsffi_front = CDLL("obs-frontend-api")  # windows
# G.obsffi_front = CDLL(find_library("obs-frontend-api")) # Linux/Mac


bvid = ''
redis_config = {}
local_plugin_enabled = True
upload_profile = ''
profile_list_prop = None
profile_config = {'defaultProfile': '', 'profiles': [], 'bvidProfiles': {}}
profile_config_path = ''
property_handles = {}
PLUGIN_SWITCH_KEY = 'biliup:plugin-enabled'
DISABLED_SWITCH_VALUES = {'0', 'false', 'off'}
PROFILE_PATTERN = re.compile(r'^[a-z0-9][a-z0-9._-]{0,63}$')
BVID_PATTERN = re.compile(r'^BV[0-9A-Za-z]+$')
PROFILE_CONFIG_DIRECTORY = '.biliup'
PROFILE_CONFIG_FILENAME = 'profiles.json'
LANGUAGE_ZH = 'zh-CN'
LANGUAGE_EN = 'en-US'
current_language = LANGUAGE_EN
TRANSLATIONS = {
    LANGUAGE_EN: {
        'bvid': 'BVID to upload',
        'auto_enqueue': 'Auto enqueue recordings',
        'upload_profile': 'Upload profile',
        'reload_profiles': 'Reload profiles from config',
        'redis_host': 'Redis host',
        'redis_port': 'Redis port',
        'redis_database': 'Redis database',
        'uploader_default': '(uploader default)',
        'uploader_default_named': '(uploader default: {name})',
        'not_in_config': '{uid} (not in config)',
    },
    LANGUAGE_ZH: {
        'bvid': '要上传的 BVID',
        'auto_enqueue': '自动入队录制',
        'upload_profile': '上传账号',
        'reload_profiles': '从配置重新加载账号',
        'redis_host': 'Redis 主机',
        'redis_port': 'Redis 端口',
        'redis_database': 'Redis 数据库',
        'uploader_default': '（上传端默认账号）',
        'uploader_default_named': '（上传端默认账号：{name}）',
        'not_in_config': '{uid}（不在配置中）',
    },
}


class _DuplicateKeyRecorder:
    '''记录 JSON 中重复的对象键；重复键以最后一个值为准。'''

    def __init__(self):
        self.duplicates = []

    def hook(self, pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                self.duplicates.append(key)
            result[key] = value
        return result


def is_plugin_enabled(r):
    '''读取插件总开关；读取失败按停用处理。'''
    try:
        value = r.get(PLUGIN_SWITCH_KEY)
    except Exception as exc:
        print(f'[handle_stop] read {PLUGIN_SWITCH_KEY} failed: {exc}')
        return False
    if value is None:
        return True
    if isinstance(value, bytes):
        value = value.decode('utf-8', errors='replace')
    return str(value).strip().lower() not in DISABLED_SWITCH_VALUES


def normalize_profile(value):
    '''校验并规范化单个 profile 名称。'''
    name = str(value or '').strip()
    if not name:
        return ''
    if not PROFILE_PATTERN.match(name):
        print(f'[handle_stop] invalid profile {name!r}; ignored')
        return ''
    return name


def get_obs_language():
    '''根据 OBS 当前 locale 选择配置页语言；失败或未知时回退英文。'''
    try:
        locale = S.obs_get_locale()
    except Exception as exc:
        print(f'[handle_stop] read OBS locale failed: {exc}')
        return LANGUAGE_EN
    if isinstance(locale, bytes):
        locale = locale.decode('utf-8', errors='replace')
    normalized = str(locale or '').strip().lower()
    if normalized.startswith('zh'):
        return LANGUAGE_ZH
    return LANGUAGE_EN


def set_current_language():
    '''刷新配置页语言，返回语言是否发生变化。'''
    global current_language
    language = get_obs_language()
    changed = language != current_language
    current_language = language
    return changed


def translate(key, **kwargs):
    '''按当前 OBS 语言取配置页文案；缺失键回退英文。'''
    table = TRANSLATIONS.get(current_language, TRANSLATIONS[LANGUAGE_EN])
    text = table.get(key)
    if text is None:
        text = TRANSLATIONS[LANGUAGE_EN].get(key, key)
    if kwargs:
        try:
            return text.format(**kwargs)
        except (KeyError, ValueError):
            return text
    return text


def update_property_labels():
    '''语言变化时更新已创建的配置项标签。'''
    for key, prop in property_handles.items():
        if prop is None:
            continue
        try:
            S.obs_property_set_description(prop, translate(key))
        except Exception as exc:
            print(f'[handle_stop] update property label {key} failed: {exc}')


def get_profile_config_path():
    '''全局 profile 配置位于 OBS 录制产出目录的 .biliup 子目录。'''
    return Path(get_rec_path()) / PROFILE_CONFIG_DIRECTORY / PROFILE_CONFIG_FILENAME


def load_profile_config():
    '''读取并校验全局 profiles.json；失败时返回空配置，不中断 OBS。'''
    global profile_config
    global profile_config_path
    empty_config = {'defaultProfile': '', 'profiles': [], 'bvidProfiles': {}}
    try:
        path = get_profile_config_path()
    except Exception as exc:
        print(f'[handle_stop] resolve profile config path failed: {exc}')
        profile_config = empty_config
        profile_config_path = ''
        return profile_config
    profile_config_path = str(path)

    duplicate_keys = _DuplicateKeyRecorder()
    try:
        with path.open('r', encoding='utf-8-sig') as file:
            data = json.load(file, object_pairs_hook=duplicate_keys.hook)
    except FileNotFoundError:
        print(f'[handle_stop] profile config not found: {path}')
        profile_config = empty_config
        return profile_config
    except Exception as exc:
        print(f'[handle_stop] read profile config failed: {path}: {exc}')
        profile_config = empty_config
        return profile_config

    if not isinstance(data, dict):
        print(f'[handle_stop] profile config must be a JSON object: {path}')
        profile_config = empty_config
        return profile_config

    for key in duplicate_keys.duplicates:
        print(f'[handle_stop] duplicate profile config key {key!r}; last value used')

    raw_profiles = data.get('profiles', [])
    if not isinstance(raw_profiles, list):
        print(f'[handle_stop] profile config profiles must be an array: {path}')
        raw_profiles = []

    profiles = []
    seen = set()
    for item in raw_profiles:
        if not isinstance(item, dict):
            print('[handle_stop] profile config item is not an object; ignored')
            continue
        uid = normalize_profile(item.get('uid', ''))
        if not uid:
            continue
        if uid in seen:
            print(f'[handle_stop] duplicate profile uid {uid!r}; ignored')
            continue
        name = str(item.get('name') or '').strip() or uid
        profiles.append({'uid': uid, 'name': name})
        seen.add(uid)

    default_profile = normalize_profile(data.get('defaultProfile', ''))
    if default_profile and default_profile not in seen:
        print(f'[handle_stop] defaultProfile {default_profile!r} is not in profiles; ignored')
        default_profile = ''

    raw_bvid_profiles = data.get('bvidProfiles', {})
    if raw_bvid_profiles is None:
        raw_bvid_profiles = {}
    if not isinstance(raw_bvid_profiles, dict):
        print(f'[handle_stop] profile config bvidProfiles must be an object: {path}')
        raw_bvid_profiles = {}
    bvid_profiles = {}
    for raw_bvid, raw_uid in raw_bvid_profiles.items():
        bvid_key = str(raw_bvid)
        if not BVID_PATTERN.fullmatch(bvid_key):
            print(f'[handle_stop] invalid bvidProfiles key {bvid_key!r}; ignored')
            continue
        uid = normalize_profile(raw_uid)
        if not uid:
            continue
        if uid not in seen:
            print(f'[handle_stop] bvidProfiles {bvid_key!r} references unknown profile {uid!r}; ignored')
            continue
        if bvid_key in bvid_profiles:
            print(f'[handle_stop] duplicate bvidProfiles key {bvid_key!r}; ignored')
            continue
        bvid_profiles[bvid_key] = uid

    profile_config = {
        'defaultProfile': default_profile,
        'profiles': profiles,
        'bvidProfiles': bvid_profiles,
    }
    print(f'[handle_stop] loaded {len(profiles)} profile(s) and {len(bvid_profiles)} BVID binding(s) from {path}')
    return profile_config


def normalize_bvid(value):
    '''规范化 BVID 输入；绑定查找保留原始大小写。'''
    return str(value or '').strip()


def get_bound_profile(bvid_value):
    '''返回 BVID 绑定的 UID；无绑定或 BVID 格式非法时返回空字符串。'''
    normalized = normalize_bvid(bvid_value)
    if not normalized or not BVID_PATTERN.fullmatch(normalized):
        return ''
    return profile_config.get('bvidProfiles', {}).get(normalized, '')


def apply_bvid_binding(settings):
    '''BVID 有绑定时，把当前上传 profile 切换到绑定 UID。'''
    global upload_profile
    bound = get_bound_profile(bvid)
    if not bound:
        return False
    if upload_profile != bound:
        previous = upload_profile or '(empty)'
        print(f'[handle_stop] BVID {bvid} is bound to profile {bound}; overriding profile {previous}')
        upload_profile = bound
        S.obs_data_set_string(settings, 'upload_profile', bound)
    return True


def populate_profile_list(selected):
    '''用全局配置重建 OBS 下拉框，并保留不在配置中的当前选择。'''
    global profile_list_prop
    if profile_list_prop is None:
        return
    S.obs_property_list_clear(profile_list_prop)
    default_uid = profile_config.get('defaultProfile', '')
    default_name = ''
    for item in profile_config.get('profiles', []):
        if item['uid'] == default_uid:
            default_name = item['name']
            break
    default_label = translate('uploader_default_named', name=default_name) if default_name else translate('uploader_default')
    S.obs_property_list_add_string(profile_list_prop, default_label, '')
    known_uids = set()
    for item in profile_config.get('profiles', []):
        uid = item['uid']
        name = item['name']
        label = name if name == uid else f'{name} ({uid})'
        S.obs_property_list_add_string(profile_list_prop, label, uid)
        known_uids.add(uid)
    if selected and selected not in known_uids:
        S.obs_property_list_add_string(profile_list_prop, translate('not_in_config', uid=selected), selected)


def profile_list_contains(value):
    '''检查下拉框是否已包含指定值，避免无谓重建。'''
    global profile_list_prop
    if profile_list_prop is None:
        return False
    try:
        count = S.obs_property_list_item_count(profile_list_prop)
        for index in range(count):
            if S.obs_property_list_item_string(profile_list_prop, index) == value:
                return True
    except Exception:
        return False
    return False


def build_queue_payload(filename, bvid_value, profile):
    '''构造队列 JSON；profile 为空时不写该字段。'''
    payload = {
        'filename': filename,
        'bvid': bvid_value,
    }
    normalized_profile = normalize_profile(profile)
    if normalized_profile:
        payload['profile'] = normalized_profile
    return json.dumps(payload)


def wrap(funcname, restype, argtypes=None, use_lib=None):
    """Simplify wrapping ctypes functions"""
    if use_lib is not None:
        func = getattr(use_lib, funcname)
    else:
        func = getattr(G.obsffi, funcname)
    func.restype = restype
    if argtypes is not None:
        func.argtypes = argtypes
    G.__dict__[funcname] = func


class Config(Structure):
    pass


wrap("obs_frontend_get_profile_config", POINTER(Config), use_lib=G.obsffi_front)
wrap("config_get_string", c_char_p, argtypes=[POINTER(Config), c_char_p, c_char_p])


def get_rec_path() -> str:
    cfg = G.obs_frontend_get_profile_config()
    e = lambda x: x.encode("utf-8")
    return G.config_get_string(cfg, e("AdvOut"), e("RecFilePath")).decode("utf-8")


VIDEO_EXTENSIONS = {'.mkv', '.mp4', '.flv', '.ts', '.mov'}


def get_recorded_file():
    '''从录制目录获取最新的视频文件。'''
    base_path = Path(get_rec_path())
    candidates = [
        path for path in base_path.iterdir()
        if path.is_file() and path.suffix.lower() in VIDEO_EXTENSIONS
    ]
    if not candidates:
        raise FileNotFoundError(f'no video file found in {base_path}')
    candidates.sort(key=lambda path: path.stat().st_mtime)
    file_path = candidates[-1]
    print(f"recorded file in { file_path }")
    return file_path


def handle_rec_pause():
    sh = S.obs_output_get_signal_handler(S.obs_frontend_get_recording_output())
    S.signal_handler_connect(sh, "pause", rec_pause_callback)


def handle_rec_stop():
    sh = S.obs_output_get_signal_handler(S.obs_frontend_get_recording_output())
    S.signal_handler_connect(sh, "stop", rec_stop_callback)


def rec_pause_callback(calldata):
    print('output paused')
    # print(calldata)
    #out = S.calldata_ptr(calldata, "output") # bad type
    r = redis.StrictRedis(host=redis_config['host'], port=redis_config['port'], db=redis_config['database'])
    r.set('obs:record', 'paused')


def rec_stop_callback(calldata):
    print('output stop')
    r = redis.StrictRedis(host=redis_config['host'], port=redis_config['port'], db=redis_config['database'])
    r.set('obs:record', 'stop')
    bound_profile = get_bound_profile(bvid)
    if bound_profile and upload_profile != bound_profile:
        print(
            f'[handle_stop] BVID {bvid} is bound to profile {bound_profile} '
            f'but current profile is {upload_profile!r}; skip enqueue'
        )
        return
    if not local_plugin_enabled:
        print('[handle_stop] local plugin switch disabled; skip enqueue')
        return
    if not is_plugin_enabled(r):
        print(f'[handle_stop] {PLUGIN_SWITCH_KEY} is disabled; skip enqueue')
        return
    record_path = get_recorded_file()
    effective_profile = bound_profile or upload_profile
    json_str = build_queue_payload(Path(record_path).name, bvid, effective_profile)
    r.rpush('biliup:render-list', json_str)
    print(f'render append {json_str}')
    # r.xadd('stream-video-render', {'file': str(record_path)})
    # redis.StrictRedis(host=redis_config['host'], port=redis_config['port'], db=redis_config['database']).set('obs:record', 'stop')


def on_load(event):
    print("1 execute on load")
    # print(event)
    # if event == S.OBS_FRONTEND_EVENT_RECORDING_STARTED:
    #     handle_rec_pause()


def script_load(settings):
    global bvid
    global local_plugin_enabled
    global upload_profile
    global redis_config
    print("0 script loaded")
    S.obs_frontend_add_event_callback(on_load)
    set_current_language()
    # 启动时读取属性
    bvid = normalize_bvid(S.obs_data_get_string(settings, "bvid"))
    local_plugin_enabled = S.obs_data_get_bool(settings, "plugin_enabled")
    load_profile_config()
    raw_upload_profile = S.obs_data_get_string(settings, "upload_profile")
    upload_profile = normalize_profile(raw_upload_profile)
    if raw_upload_profile != upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    apply_bvid_binding(settings)
    populate_profile_list(upload_profile)
    if upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    redis_config['host'] = S.obs_data_get_string(settings, "redis_host")
    redis_config['port'] = S.obs_data_get_int(settings, "redis_port")
    redis_config['database'] = S.obs_data_get_int(settings, "redis_database")
    print(f"loaded config bvid={ bvid }, local_plugin_enabled={ local_plugin_enabled }, language={ current_language }, profile_config={ profile_config_path }, upload_profile={ upload_profile }, redis_config={ str(redis_config) }")
    handle_rec_pause()
    handle_rec_stop()
    redis.StrictRedis(host=redis_config['host'], port=redis_config['port'], db=redis_config['database']).set('obs:status', 'load')


def script_update(settings):
    global bvid
    global local_plugin_enabled
    global upload_profile
    global redis_config
    language_changed = set_current_language()
    bvid_changed = S.obs_data_get_string(settings, "bvid")
    redis_host_changed = S.obs_data_get_string(settings, "redis_host")
    redis_port_changed = S.obs_data_get_int(settings, "redis_port")
    redis_database_changed = S.obs_data_get_int(settings, "redis_database")
    local_plugin_enabled = S.obs_data_get_bool(settings, "plugin_enabled")
    raw_upload_profile = S.obs_data_get_string(settings, "upload_profile")
    upload_profile = normalize_profile(raw_upload_profile)
    if raw_upload_profile != upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    bvid = normalize_bvid(bvid_changed)
    apply_bvid_binding(settings)
    if language_changed:
        update_property_labels()
    if language_changed or not profile_list_contains(upload_profile or ''):
        populate_profile_list(upload_profile)
    if upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    if redis_host_changed != '': redis_config['host'] = redis_host_changed
    if redis_port_changed != '': redis_config['port'] = redis_port_changed
    if redis_database_changed != '': redis_config['database'] = redis_database_changed


def refresh_config(props, prop, settings):
    global bvid
    global local_plugin_enabled
    language_changed = set_current_language()
    bvid_changed = S.obs_data_get_string(settings, "bvid")
    redis_host_changed = S.obs_data_get_string(settings, "redis_host")
    redis_port_changed = S.obs_data_get_int(settings, "redis_port")
    redis_database_changed = S.obs_data_get_int(settings, "redis_database")
    local_plugin_enabled = S.obs_data_get_bool(settings, "plugin_enabled")
    bvid = normalize_bvid(bvid_changed)
    apply_bvid_binding(settings)
    if language_changed:
        update_property_labels()
    if language_changed or not profile_list_contains(upload_profile or ''):
        populate_profile_list(upload_profile)
    if redis_host_changed != '': redis_config['host'] = redis_host_changed
    if redis_port_changed != '': redis_config['port'] = redis_port_changed
    if redis_database_changed != '': redis_config['database'] = redis_database_changed


def refresh_profile_selection(props, prop, settings):
    global upload_profile
    raw_upload_profile = S.obs_data_get_string(settings, "upload_profile")
    upload_profile = normalize_profile(raw_upload_profile)
    if raw_upload_profile != upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    bound_profile = get_bound_profile(bvid)
    if bound_profile and upload_profile != bound_profile:
        previous = upload_profile or '(empty)'
        print(f'[handle_stop] BVID {bvid} is bound to profile {bound_profile}; correcting selected profile {previous}')
        upload_profile = bound_profile
        S.obs_data_set_string(settings, "upload_profile", bound_profile)


def refresh_profiles_clicked(props, prop):
    load_profile_config()
    populate_profile_list(upload_profile)
    return True


def script_properties():
    global profile_list_prop
    set_current_language()
    property_handles.clear()
    if not profile_config_path:
        load_profile_config()
    props = S.obs_properties_create()
    upload_bvid_input = S.obs_properties_add_text(
        props, "bvid", translate('bvid'), S.OBS_TEXT_DEFAULT
    )
    local_plugin_input = S.obs_properties_add_bool(
        props, "plugin_enabled", translate('auto_enqueue')
    )
    profile_list_prop = S.obs_properties_add_list(
        props, "upload_profile", translate('upload_profile'), S.OBS_COMBO_TYPE_LIST, S.OBS_COMBO_FORMAT_STRING
    )
    populate_profile_list(upload_profile)
    refresh_button = S.obs_properties_add_button(
        props, "refresh_profiles", translate('reload_profiles'), refresh_profiles_clicked
    )
    redis_host_input = S.obs_properties_add_text(
        props, "redis_host", translate('redis_host'), S.OBS_TEXT_DEFAULT
    )
    redis_port_input = S.obs_properties_add_int(
        props, "redis_port", translate('redis_port'), 1000, 65535, 1
    )
    redis_database_input = S.obs_properties_add_int(
        props, "redis_database", translate('redis_database'), 0, 16, 1
    )
    property_handles.update({
        'bvid': upload_bvid_input,
        'auto_enqueue': local_plugin_input,
        'upload_profile': profile_list_prop,
        'reload_profiles': refresh_button,
        'redis_host': redis_host_input,
        'redis_port': redis_port_input,
        'redis_database': redis_database_input,
    })
    S.obs_property_set_modified_callback(upload_bvid_input, refresh_config)
    S.obs_property_set_modified_callback(local_plugin_input, refresh_config)
    S.obs_property_set_modified_callback(profile_list_prop, refresh_profile_selection)
    S.obs_property_set_modified_callback(redis_host_input, refresh_config)
    S.obs_property_set_modified_callback(redis_port_input, refresh_config)
    S.obs_property_set_modified_callback(redis_database_input, refresh_config)
    return props


def script_unload():
    global profile_list_prop
    profile_list_prop = None
    property_handles.clear()


def script_defaults(settings):
    S.obs_data_set_default_bool(settings, 'plugin_enabled', True)
    S.obs_data_set_default_string(settings, 'upload_profile', '')
    S.obs_data_set_default_string(settings, 'redis_host', '127.0.0.1')
    S.obs_data_set_default_int(settings, 'redis_port', 6379)
    S.obs_data_set_default_int(settings, 'redis_database', 0)
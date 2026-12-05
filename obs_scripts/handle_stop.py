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
profile_config = {'defaultProfile': '', 'profiles': []}
profile_config_path = ''
PLUGIN_SWITCH_KEY = 'biliup:plugin-enabled'
DISABLED_SWITCH_VALUES = {'0', 'false', 'off'}
PROFILE_PATTERN = re.compile(r'^[a-z0-9][a-z0-9._-]{0,63}$')
PROFILE_CONFIG_DIRECTORY = '.biliup'
PROFILE_CONFIG_FILENAME = 'profiles.json'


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


def get_profile_config_path():
    '''全局 profile 配置位于 OBS 录制产出目录的 .biliup 子目录。'''
    return Path(get_rec_path()) / PROFILE_CONFIG_DIRECTORY / PROFILE_CONFIG_FILENAME


def load_profile_config():
    '''读取并校验全局 profiles.json；失败时返回空配置，不中断 OBS。'''
    global profile_config
    global profile_config_path
    empty_config = {'defaultProfile': '', 'profiles': []}
    try:
        path = get_profile_config_path()
    except Exception as exc:
        print(f'[handle_stop] resolve profile config path failed: {exc}')
        profile_config = empty_config
        profile_config_path = ''
        return profile_config
    profile_config_path = str(path)

    try:
        with path.open('r', encoding='utf-8-sig') as file:
            data = json.load(file)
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

    profile_config = {'defaultProfile': default_profile, 'profiles': profiles}
    print(f'[handle_stop] loaded {len(profiles)} profile(s) from {path}')
    return profile_config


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
    default_label = f'(uploader default: {default_name})' if default_name else '(uploader default)'
    S.obs_property_list_add_string(profile_list_prop, default_label, '')
    known_uids = set()
    for item in profile_config.get('profiles', []):
        uid = item['uid']
        name = item['name']
        label = name if name == uid else f'{name} ({uid})'
        S.obs_property_list_add_string(profile_list_prop, label, uid)
        known_uids.add(uid)
    if selected and selected not in known_uids:
        S.obs_property_list_add_string(profile_list_prop, f'{selected} (not in config)', selected)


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
    if not local_plugin_enabled:
        print('[handle_stop] local plugin switch disabled; skip enqueue')
        return
    if not is_plugin_enabled(r):
        print(f'[handle_stop] {PLUGIN_SWITCH_KEY} is disabled; skip enqueue')
        return
    record_path = get_recorded_file()
    json_str = build_queue_payload(Path(record_path).name, bvid, upload_profile)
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
    # 启动时读取属性
    bvid = S.obs_data_get_string(settings, "bvid")
    local_plugin_enabled = S.obs_data_get_bool(settings, "plugin_enabled")
    load_profile_config()
    raw_upload_profile = S.obs_data_get_string(settings, "upload_profile")
    upload_profile = normalize_profile(raw_upload_profile)
    if raw_upload_profile != upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    populate_profile_list(upload_profile)
    if upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    redis_config['host'] = S.obs_data_get_string(settings, "redis_host")
    redis_config['port'] = S.obs_data_get_int(settings, "redis_port")
    redis_config['database'] = S.obs_data_get_int(settings, "redis_database")
    print(f"loaded config bvid={ bvid }, local_plugin_enabled={ local_plugin_enabled }, profile_config={ profile_config_path }, upload_profile={ upload_profile }, redis_config={ str(redis_config) }")
    handle_rec_pause()
    handle_rec_stop()
    redis.StrictRedis(host=redis_config['host'], port=redis_config['port'], db=redis_config['database']).set('obs:status', 'load')


def script_update(settings):
    global bvid
    global local_plugin_enabled
    global upload_profile
    global redis_config
    bvid_changed = S.obs_data_get_string(settings, "bvid")
    redis_host_changed = S.obs_data_get_string(settings, "redis_host")
    redis_port_changed = S.obs_data_get_int(settings, "redis_port")
    redis_database_changed = S.obs_data_get_int(settings, "redis_database")
    local_plugin_enabled = S.obs_data_get_bool(settings, "plugin_enabled")
    raw_upload_profile = S.obs_data_get_string(settings, "upload_profile")
    upload_profile = normalize_profile(raw_upload_profile)
    if raw_upload_profile != upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    if not profile_list_contains(upload_profile or ''):
        populate_profile_list(upload_profile)
    if upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)
    if bvid_changed != '': bvid = bvid_changed
    if redis_host_changed != '': redis_config['host'] = redis_host_changed
    if redis_port_changed != '': redis_config['port'] = redis_port_changed
    if redis_database_changed != '': redis_config['database'] = redis_database_changed


def refresh_config(props, prop, settings):
    global bvid
    global local_plugin_enabled
    bvid_changed = S.obs_data_get_string(settings, "bvid")
    redis_host_changed = S.obs_data_get_string(settings, "redis_host")
    redis_port_changed = S.obs_data_get_int(settings, "redis_port")
    redis_database_changed = S.obs_data_get_int(settings, "redis_database")
    local_plugin_enabled = S.obs_data_get_bool(settings, "plugin_enabled")
    if bvid_changed != '': bvid = bvid_changed
    if redis_host_changed != '': redis_config['host'] = redis_host_changed
    if redis_port_changed != '': redis_config['port'] = redis_port_changed
    if redis_database_changed != '': redis_config['database'] = redis_database_changed


def refresh_profile_selection(props, prop, settings):
    global upload_profile
    raw_upload_profile = S.obs_data_get_string(settings, "upload_profile")
    upload_profile = normalize_profile(raw_upload_profile)
    if raw_upload_profile != upload_profile:
        S.obs_data_set_string(settings, "upload_profile", upload_profile)


def refresh_profiles_clicked(props, prop):
    load_profile_config()
    populate_profile_list(upload_profile)
    return True


def script_properties():
    global profile_list_prop
    if not profile_config_path:
        load_profile_config()
    props = S.obs_properties_create()
    upload_bvid_input = S.obs_properties_add_text(
        props, "bvid", "BVID will be upload", S.OBS_TEXT_DEFAULT
    )
    local_plugin_input = S.obs_properties_add_bool(
        props, "plugin_enabled", "Auto enqueue recordings"
    )
    profile_list_prop = S.obs_properties_add_list(
        props, "upload_profile", "Upload profile", S.OBS_COMBO_TYPE_LIST, S.OBS_COMBO_FORMAT_STRING
    )
    populate_profile_list(upload_profile)
    S.obs_properties_add_button(
        props, "refresh_profiles", "Reload profiles from config", refresh_profiles_clicked
    )
    redis_host_input = S.obs_properties_add_text(
        props, "redis_host", "redis host", S.OBS_TEXT_DEFAULT
    )
    redis_port_input = S.obs_properties_add_int(
        props, "redis_port", "redis port", 1000, 65535, 1
    )
    redis_database_input = S.obs_properties_add_int(
        props, "redis_database", "redis database", 0, 16, 1
    )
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


def script_defaults(settings):
    S.obs_data_set_default_bool(settings, 'plugin_enabled', True)
    S.obs_data_set_default_string(settings, 'upload_profile', '')
    S.obs_data_set_default_string(settings, 'redis_host', '127.0.0.1')
    S.obs_data_set_default_int(settings, 'redis_port', 6379)
    S.obs_data_set_default_int(settings, 'redis_database', 0)
import contextlib
import ctypes
import importlib.util
import io
import json
import sys
import tempfile
import types
import unittest
from pathlib import Path


HANDLE_STOP_PATH = Path(__file__).resolve().parents[1] / 'handle_stop.py'


class FakeObsLibrary:
    def __getattr__(self, name):
        if name.startswith('__'):
            raise AttributeError(name)

        def function(*args, **kwargs):
            return None

        function.restype = None
        function.argtypes = None
        return function


class FakeRedis:
    def __init__(self):
        self.values = {}
        self.set_calls = []
        self.rpush_calls = []

    def get(self, key):
        return self.values.get(key)

    def set(self, key, value):
        self.values[key] = value
        self.set_calls.append((key, value))

    def rpush(self, key, value):
        self.rpush_calls.append((key, value))


class FakeRedisModule(types.ModuleType):
    def __init__(self):
        super().__init__('redis')
        self.instances = []

    def StrictRedis(self, **kwargs):
        instance = FakeRedis()
        self.instances.append(instance)
        return instance


class FakeObsPython(types.ModuleType):
    OBS_TEXT_DEFAULT = 0
    OBS_COMBO_TYPE_LIST = 0
    OBS_COMBO_FORMAT_STRING = 0

    def __init__(self):
        super().__init__('obspython')
        self.set_calls = []
        self.signal_handlers = {}

    def obs_data_get_string(self, settings, key):
        return str(settings.get(key, ''))

    def obs_data_get_bool(self, settings, key):
        return bool(settings.get(key, False))

    def obs_data_get_int(self, settings, key):
        return int(settings.get(key, 0))

    def obs_data_set_string(self, settings, key, value):
        settings[key] = value
        self.set_calls.append((key, value))

    def obs_data_set_default_bool(self, settings, key, value):
        settings.setdefault(key, value)

    def obs_data_set_default_string(self, settings, key, value):
        settings.setdefault(key, value)

    def obs_data_set_default_int(self, settings, key, value):
        settings.setdefault(key, value)

    def obs_frontend_add_event_callback(self, callback):
        pass

    def obs_frontend_get_recording_output(self):
        return object()

    def obs_output_get_signal_handler(self, output):
        return object()

    def signal_handler_connect(self, handler, name, callback):
        self.signal_handlers[name] = callback

    def obs_properties_create(self):
        return object()

    def obs_properties_add_text(self, props, name, label, text_type):
        return object()

    def obs_properties_add_bool(self, props, name, label):
        return object()

    def obs_properties_add_list(self, props, name, label, list_type, format_type):
        return object()

    def obs_properties_add_button(self, props, name, label, callback):
        return object()

    def obs_properties_add_int(self, props, name, label, minimum, maximum, step):
        return object()

    def obs_property_set_modified_callback(self, prop, callback):
        pass

    def obs_property_list_clear(self, prop):
        pass

    def obs_property_list_add_string(self, prop, label, value):
        pass

    def obs_property_list_item_count(self, prop):
        return 0

    def obs_property_list_item_string(self, prop, index):
        return ''


def load_handle_stop(rec_path):
    fake_obs = FakeObsPython()
    fake_redis = FakeRedisModule()
    fake_library = FakeObsLibrary()

    original_obspython = sys.modules.get('obspython')
    original_redis = sys.modules.get('redis')
    original_cdll = ctypes.CDLL
    sys.modules['obspython'] = fake_obs
    sys.modules['redis'] = fake_redis
    ctypes.CDLL = lambda name: fake_library
    try:
        spec = importlib.util.spec_from_file_location('handle_stop_stub', str(HANDLE_STOP_PATH))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    finally:
        ctypes.CDLL = original_cdll
        if original_obspython is None:
            sys.modules.pop('obspython', None)
        else:
            sys.modules['obspython'] = original_obspython
        if original_redis is None:
            sys.modules.pop('redis', None)
        else:
            sys.modules['redis'] = original_redis

    module.get_rec_path = lambda: str(rec_path)
    return module, fake_obs, fake_redis


class HandleStopStubTests(unittest.TestCase):
    def setUp(self):
        self.tempdir = tempfile.TemporaryDirectory()
        self.rec_path = Path(self.tempdir.name)
        (self.rec_path / '.biliup').mkdir()
        self.profile_config_path = self.rec_path / '.biliup' / 'profiles.json'
        self.settings = {
            'bvid': '',
            'plugin_enabled': True,
            'upload_profile': '',
            'redis_host': '127.0.0.1',
            'redis_port': 6379,
            'redis_database': 0,
        }
        self.module, self.obs, self.redis_module = load_handle_stop(self.rec_path)

    def tearDown(self):
        self.tempdir.cleanup()

    def write_profiles(self, data):
        self.profile_config_path.write_text(json.dumps(data, ensure_ascii=False), encoding='utf-8')

    def write_profiles_raw(self, text):
        self.profile_config_path.write_text(text, encoding='utf-8')

    def capture(self, function, *args):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            result = function(*args)
        return result, output.getvalue()

    def base_profiles(self):
        return {
            'version': 1,
            'defaultProfile': '3465585',
            'profiles': [
                {'uid': '3465585', 'name': 'primary'},
                {'uid': '6499366', 'name': 'secondary'},
            ],
            'bvidProfiles': {
                'BV1bound': '3465585',
            },
        }

    def test_bound_bvid_switches_profile_on_load(self):
        self.write_profiles(self.base_profiles())
        self.settings['bvid'] = 'BV1bound'
        self.settings['upload_profile'] = '6499366'

        _, output = self.capture(self.module.script_load, self.settings)

        self.assertEqual(self.settings['upload_profile'], '3465585')
        self.assertEqual(self.module.bvid, 'BV1bound')
        self.assertEqual(self.module.upload_profile, '3465585')
        self.assertIn('is bound to profile 3465585', output)

    def test_bound_bvid_switches_profile_on_update(self):
        self.write_profiles(self.base_profiles())
        self.settings['bvid'] = 'BV1free'
        self.settings['upload_profile'] = '6499366'
        _, _ = self.capture(self.module.script_load, self.settings)

        self.settings['bvid'] = 'BV1bound'
        _, output = self.capture(self.module.script_update, self.settings)

        self.assertEqual(self.settings['upload_profile'], '3465585')
        self.assertEqual(self.module.bvid, 'BV1bound')
        self.assertIn('is bound to profile 3465585', output)

    def test_manual_selection_is_corrected(self):
        self.write_profiles(self.base_profiles())
        self.settings['bvid'] = 'BV1bound'
        self.settings['upload_profile'] = '3465585'
        _, _ = self.capture(self.module.script_load, self.settings)

        self.settings['upload_profile'] = '6499366'
        _, output = self.capture(
            self.module.refresh_profile_selection, None, None, self.settings
        )

        self.assertEqual(self.settings['upload_profile'], '3465585')
        self.assertEqual(self.module.upload_profile, '3465585')
        self.assertIn('correcting selected profile 6499366', output)

    def test_stop_blocks_mismatched_profile_after_record_stop(self):
        self.write_profiles(self.base_profiles())
        self.settings['bvid'] = 'BV1bound'
        self.settings['upload_profile'] = '3465585'
        _, _ = self.capture(self.module.script_load, self.settings)
        self.module.upload_profile = '6499366'

        _, output = self.capture(self.module.rec_stop_callback, None)

        redis = self.redis_module.instances[-1]
        self.assertEqual(redis.rpush_calls, [])
        self.assertIn(('obs:record', 'stop'), redis.set_calls)
        self.assertIn('BV1bound', output)
        self.assertIn('3465585', output)
        self.assertIn('6499366', output)
        self.assertIn('skip enqueue', output)

    def test_unbound_bvid_keeps_selection_and_enqueues(self):
        profiles = self.base_profiles()
        profiles['bvidProfiles'] = {}
        self.write_profiles(profiles)
        (self.rec_path / 'rec.mkv').write_bytes(b'stub')
        self.settings['bvid'] = 'BV1free'
        self.settings['upload_profile'] = '6499366'
        _, _ = self.capture(self.module.script_load, self.settings)

        _, output = self.capture(self.module.rec_stop_callback, None)

        redis = self.redis_module.instances[-1]
        self.assertEqual(redis.rpush_calls[0][0], 'biliup:render-list')
        payload = json.loads(redis.rpush_calls[0][1])
        self.assertEqual(payload['filename'], 'rec.mkv')
        self.assertEqual(payload['bvid'], 'BV1free')
        self.assertEqual(payload['profile'], '6499366')
        self.assertIn('render append', output)

    def test_clearing_bvid_releases_binding(self):
        self.write_profiles(self.base_profiles())
        self.settings['bvid'] = 'BV1bound'
        self.settings['upload_profile'] = '6499366'
        _, _ = self.capture(self.module.script_load, self.settings)
        self.assertEqual(self.settings['upload_profile'], '3465585')

        self.settings['bvid'] = ''
        self.settings['upload_profile'] = '6499366'
        _, _ = self.capture(self.module.script_update, self.settings)

        self.assertEqual(self.module.bvid, '')
        self.assertEqual(self.module.upload_profile, '6499366')
        self.assertEqual(self.settings['upload_profile'], '6499366')

        _, output = self.capture(
            self.module.refresh_profile_selection, None, None, self.settings
        )
        self.assertEqual(self.settings['upload_profile'], '6499366')
        self.assertNotIn('is bound to profile', output)

    def test_invalid_and_duplicate_bindings_are_ignored(self):
        self.write_profiles_raw(
            json.dumps(
                {
                    'version': 1,
                    'defaultProfile': '3465585',
                    'profiles': [
                        {'uid': '3465585', 'name': 'primary'},
                        {'uid': '6499366', 'name': 'secondary'},
                    ],
                },
                ensure_ascii=False,
            ).replace(
                '"profiles": [',
                '"bvidProfiles": {'
                '"invalid": "3465585", '
                '"BV1unknown": "9999999", '
                '"BV1dup": "3465585", '
                '"BV1dup": "6499366", '
                '"BV1Case": "3465585"'
                '}, "profiles": [',
                1,
            )
        )

        profile_config, output = self.capture(self.module.load_profile_config)

        self.assertEqual(
            profile_config['bvidProfiles'],
            {'BV1dup': '6499366', 'BV1Case': '3465585'},
        )
        self.assertIn("invalid bvidProfiles key 'invalid'", output)
        self.assertIn("references unknown profile '9999999'", output)
        self.assertIn("duplicate profile config key 'BV1dup'", output)
        self.assertEqual(self.module.get_bound_profile('BV1Case'), '3465585')
        self.assertEqual(self.module.get_bound_profile('bv1Case'), '')


if __name__ == '__main__':
    unittest.main()

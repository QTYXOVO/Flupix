import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flupix/core/bili/bili_auth.dart';
import 'package:flupix/core/bili/bili_client.dart';
import 'package:flupix/core/bili/bili_credential_store.dart';
import 'package:flupix/core/bili/bili_exceptions.dart';
import 'package:flupix/core/bili/bili_models.dart';
import 'package:flupix/core/error_log.dart';

const String _imgKey = '7cd084941338484aae1ad9425b84077c';
const String _subKey = '4932caff0ff746eab6f01bf08b70ac45';

Map<String, dynamic> _loggedInNav({
  int mid = 4242,
  String uname = '测试用户',
  String face = 'https://i0.hdslb.com/face.jpg',
  int vipStatus = 1,
}) => {
  'code': 0,
  'message': '0',
  'data': {
    'isLogin': true,
    'mid': mid,
    'uname': uname,
    'face': face,
    'vipStatus': vipStatus,
    'wbi_img': {
      'img_url': 'https://i0.hdslb.com/bfs/wbi/$_imgKey.png',
      'sub_url': 'https://i0.hdslb.com/bfs/wbi/$_subKey.png',
    },
  },
};

Map<String, dynamic> _notLoggedInNav() => {
  'code': -101,
  'message': '账号未登录',
  'data': {
    'isLogin': false,
    'wbi_img': {
      'img_url': 'https://i0.hdslb.com/bfs/wbi/$_imgKey.png',
      'sub_url': 'https://i0.hdslb.com/bfs/wbi/$_subKey.png',
    },
  },
};

http.Response _jsonResponse(Object body, {Map<String, String>? headers}) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    200,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      ...?headers,
    },
  );
}

class _MemorySecure {
  final Map<String, String> values = <String, String>{};

  BiliCredentialStore createStore() => BiliCredentialStore(
    read: (key) async => values[key],
    write: (key, value) async {
      values[key] = value;
    },
    delete: (key) async {
      values.remove(key);
    },
  );

  BiliCredential? readCredential() {
    final raw = values[BiliCredentialStore.storageKey];
    if (raw == null) return null;
    return BiliCredential.fromJson(
      Map<String, dynamic>.from(jsonDecode(raw) as Map),
    );
  }
}

BiliAuthService _createAuth(http.Client mock, _MemorySecure memory) {
  final client = BiliClient(httpClient: mock);
  addTearDown(client.close);
  return BiliAuthService(client: client, store: memory.createStore());
}

const BiliCredential _oldCredential = BiliCredential(
  sessdata: 'old_session',
  biliJct: 'old_jct',
  dedeUserId: '100',
  dedeUserIdCkMd5: 'old_md5',
  buvid3: 'old_buvid3',
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ErrorLog.instance.clear();
  });

  tearDown(() async {
    await ErrorLog.instance.flush();
    await ErrorLog.instance.clear();
  });

  group('parseCookieInput', () {
    test('解析分号分隔文本并忽略非法字段', () {
      final credential = parseCookieInput(
        'SESSDATA=sess%2Cvalue; bili_jct=jct123; DedeUserID=1001; '
        'DedeUserID__ckMd5=md5val; buvid3=b3; buvid4=b4; '
        'ac_time_value=acv; foo=bar; Path=/',
      );
      expect(credential.sessdata, 'sess%2Cvalue');
      expect(credential.biliJct, 'jct123');
      expect(credential.dedeUserId, '1001');
      expect(credential.dedeUserIdCkMd5, 'md5val');
      expect(credential.buvid3, 'b3');
      expect(credential.buvid4, 'b4');
      expect(credential.acTimeValue, 'acv');
      expect(credential.hasSession, isTrue);
    });

    test('支持 Cookie: 前缀、换行与合并的 Set-Cookie 文本', () {
      final multiline = parseCookieInput(
        'Cookie: SESSDATA=sess\n'
        'bili_jct=jct\n'
        'DedeUserID=42; Path=/; Domain=.bilibili.com; '
        'Expires=Wed, 21 Oct 2015 07:28:00 GMT; HttpOnly',
      );
      expect(multiline.sessdata, 'sess');
      expect(multiline.biliJct, 'jct');
      expect(multiline.dedeUserId, '42');

      final joined = parseCookieInput(
        'SESSDATA=s1; Path=/, bili_jct=j1; Path=/, '
        'ac_time_value=ac1; Path=/',
      );
      expect(joined.sessdata, 's1');
      expect(joined.biliJct, 'j1');
      expect(joined.acTimeValue, 'ac1');
    });

    test('解析 JSON 对象并忽略未知键', () {
      final credential = parseCookieInput(
        jsonEncode({
          'SESSDATA': 'json_sess',
          'bili_jct': 'json_jct',
          'DedeUserID': 77,
          'buvid3': '"quoted"',
          'unknown': 'ignored',
        }),
      );
      expect(credential.sessdata, 'json_sess');
      expect(credential.biliJct, 'json_jct');
      expect(credential.dedeUserId, '77');
      expect(credential.buvid3, 'quoted');
    });

    test('非法输入抛出可读的 BiliException', () {
      Matcher type(BiliErrorType expected) => throwsA(
        isA<BiliException>()
            .having((error) => error.type, 'type', expected)
            .having((error) => error.message, 'message', isNotEmpty),
      );

      expect(() => parseCookieInput(''), type(BiliErrorType.invalidInput));
      expect(
        () => parseCookieInput('   \n  '),
        type(BiliErrorType.invalidInput),
      );
      expect(
        () => parseCookieInput('hello world'),
        type(BiliErrorType.invalidInput),
      );
      expect(
        () => parseCookieInput('foo=bar; baz=qux'),
        type(BiliErrorType.invalidInput),
      );
      expect(
        () => parseCookieInput('{bad json'),
        type(BiliErrorType.invalidInput),
      );
      expect(
        () => parseCookieInput('{"SESSDATA":"x"'),
        type(BiliErrorType.invalidInput),
      );
      expect(
        () => parseCookieInput('[1,2,3]'),
        type(BiliErrorType.invalidInput),
      );
    });

    test('缺少 SESSDATA 抛出 notLoggedIn 并提示明确', () {
      expect(
        () => parseCookieInput('bili_jct=jct; DedeUserID=1'),
        throwsA(
          isA<BiliException>()
              .having((error) => error.type, 'type', BiliErrorType.notLoggedIn)
              .having((error) => error.message, 'message', contains('SESSDATA')),
        ),
      );
      expect(
        () => parseCookieInput('{"bili_jct":"jct"}'),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.notLoggedIn,
          ),
        ),
      );
    });
  });

  group('BiliCredentialStore', () {
    test('加密回调中仅保存单一 key 的 JSON，可读取与清除', () async {
      final memory = _MemorySecure();
      final store = memory.createStore();
      const credential = BiliCredential(
        sessdata: 'sess',
        biliJct: 'jct',
        dedeUserId: '42',
        dedeUserIdCkMd5: 'md5',
        buvid3: 'b3',
        buvid4: 'b4',
        acTimeValue: 'acv',
        refreshToken: 'rt',
      );

      await store.save(credential);
      expect(memory.values.keys, [BiliCredentialStore.storageKey]);
      final decoded =
          jsonDecode(memory.values[BiliCredentialStore.storageKey]!) as Map;
      expect(decoded['sessdata'], 'sess');
      expect(decoded['biliJct'], 'jct');
      expect(decoded['acTimeValue'], 'acv');
      expect(decoded['refreshToken'], 'rt');

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.sessdata, 'sess');
      expect(loaded.biliJct, 'jct');
      expect(loaded.dedeUserId, '42');
      expect(loaded.acTimeValue, 'acv');
      expect(loaded.refreshToken, 'rt');

      await store.clear();
      expect(memory.values, isEmpty);
      expect(await store.load(), isNull);
    });

    test('数据损坏或缺少 SESSDATA 时返回 null 且日志不泄露原文', () async {
      final memory = _MemorySecure();
      final store = memory.createStore();
      memory.values[BiliCredentialStore.storageKey] =
          'not-json-SECRET_SESSDATA_MARKER';

      expect(await store.load(), isNull);
      final logText = ErrorLog.instance.entries
          .map((entry) => '${entry.message}\n${entry.stack ?? ''}')
          .join('\n');
      expect(logText, isNot(contains('SECRET_SESSDATA_MARKER')));

      await ErrorLog.instance.clear();
      memory.values[BiliCredentialStore.storageKey] = jsonEncode({
        'bili_jct': 'only_jct',
      });
      expect(await store.load(), isNull);
      expect(
        ErrorLog.instance.entries.any(
          (entry) => entry.message.contains('读取 B 站登录凭据失败'),
        ),
        isTrue,
      );
    });

    test('保存缺少 SESSDATA 的凭据时拒绝写入', () async {
      final memory = _MemorySecure();
      final store = memory.createStore();
      await expectLater(
        store.save(const BiliCredential(biliJct: 'jct')),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.invalidInput,
          ),
        ),
      );
      expect(memory.values, isEmpty);
    });
  });

  group('扫码登录', () {
    test('createQrCode 请求参数与返回解析', () async {
      final memory = _MemorySecure();
      late http.Request captured;
      final mock = MockClient((request) async {
        captured = request;
        return _jsonResponse({
          'code': 0,
          'data': {
            'url':
                'https://passport.bilibili.com/h5-app/passport/login/scan'
                '?qrcode_key=key-123&navhide=1',
            'qrcode_key': 'key-123',
          },
        });
      });
      final auth = _createAuth(mock, memory);

      final qr = await auth.createQrCode();
      expect(qr.qrcodeKey, 'key-123');
      expect(qr.url, contains('qrcode_key=key-123'));
      expect(captured.url.host, 'passport.bilibili.com');
      expect(
        captured.url.path,
        '/x/passport-login/web/qrcode/generate',
      );
      final query = captured.url.queryParameters;
      expect(query['source'], 'main-fe-header');
      expect(query['go_url'], 'https://www.bilibili.com/');
      expect(query['web_location'], '333.1007');
    });

    test('pollQrCode 状态码映射 waiting / scanned / expired', () async {
      final memory = _MemorySecure();
      var statusCode = 86101;
      var navCalls = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navCalls++;
          return _jsonResponse(_loggedInNav());
        }
        if (request.url.path == '/x/passport-login/web/qrcode/poll') {
          expect(request.url.queryParameters['qrcode_key'], 'key-1');
          return _jsonResponse({
            'code': 0,
            'data': {'code': statusCode, 'message': ''},
          });
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      statusCode = 86101;
      final waiting = await auth.pollQrCode('key-1');
      expect(waiting.status, BiliQrStatus.waiting);
      expect(waiting.isWaiting, isTrue);
      expect(waiting.message, isNotEmpty);
      expect(waiting.user, isNull);

      statusCode = 86090;
      final scanned = await auth.pollQrCode('key-1');
      expect(scanned.status, BiliQrStatus.scanned);
      expect(scanned.isScanned, isTrue);

      statusCode = 86038;
      final expired = await auth.pollQrCode('key-1');
      expect(expired.status, BiliQrStatus.expired);
      expect(expired.isExpired, isTrue);

      expect(navCalls, 0);
      expect(auth.isLoggedIn, isFalse);
      expect(memory.values, isEmpty);
    });

    test('pollQrCode 成功从 Set-Cookie 与 data.url 提取凭据并校验 nav', () async {
      final memory = _MemorySecure();
      http.Request? navRequest;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/passport-login/web/qrcode/poll') {
          expect(request.url.queryParameters['qrcode_key'], 'key-ok');
          return _jsonResponse(
            {
              'code': 0,
              'data': {
                'url':
                    'https://passport.biligame.com/x/passport-login/web/'
                    'crossDomain?DedeUserID=888'
                    '&ac_time_value=ac-from-url'
                    '&buvid4=buvid4-from-url'
                    '&SESSDATA=ignored-from-url'
                    '&bili_jct=ignored-from-url'
                    '&gourl=https%3A%2F%2Fwww.bilibili.com',
                'refresh_token': 'refresh-123',
                'code': 0,
                'message': '',
              },
            },
            headers: {
              'set-cookie':
                  'SESSDATA=sess%2Cfromcookie; Path=/; Domain=.bilibili.com; '
                  'Expires=Wed, 21 Oct 2015 07:28:00 GMT; HttpOnly, '
                  'bili_jct=jct-from-cookie; Path=/, '
                  'DedeUserID=888; Path=/, '
                  'DedeUserID__ckMd5=ckmd5-from-cookie; Path=/, '
                  'buvid3=buvid3-from-cookie; Path=/',
            },
          );
        }
        if (request.url.path == '/x/web-interface/nav') {
          navRequest = request;
          return _jsonResponse(
            _loggedInNav(mid: 888, uname: '扫码用户', vipStatus: 1),
          );
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final result = await auth.pollQrCode('key-ok');
      expect(result.status, BiliQrStatus.success);
      expect(result.isSuccess, isTrue);
      expect(result.user?.mid, 888);
      expect(result.user?.uname, '扫码用户');
      expect(result.user?.isVip, isTrue);

      final credential = auth.credential;
      expect(credential, isNotNull);
      expect(credential!.sessdata, 'sess%2Cfromcookie');
      expect(credential.biliJct, 'jct-from-cookie');
      expect(credential.dedeUserId, '888');
      expect(credential.dedeUserIdCkMd5, 'ckmd5-from-cookie');
      expect(credential.buvid3, 'buvid3-from-cookie');
      expect(credential.buvid4, 'buvid4-from-url');
      expect(credential.acTimeValue, 'ac-from-url');
      expect(credential.refreshToken, 'refresh-123');
      expect(result.credential?.sessdata, 'sess%2Cfromcookie');

      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser?.uname, '扫码用户');
      expect(
        auth.client.wbiKeys?.imgKey,
        _imgKey,
      );
      expect(auth.client.wbiKeys?.subKey, _subKey);

      final saved = memory.readCredential();
      expect(saved?.sessdata, 'sess%2Cfromcookie');
      expect(saved?.acTimeValue, 'ac-from-url');
      expect(saved?.refreshToken, 'refresh-123');

      final cookieHeader = navRequest!.headers['cookie'] ?? '';
      expect(cookieHeader, contains('SESSDATA=sess%2Cfromcookie'));
      expect(cookieHeader, contains('ac_time_value=ac-from-url'));
    });

    test('pollQrCode 成功仅在缺少 Set-Cookie 时回退到 data.url', () async {
      final memory = _MemorySecure();
      final mock = MockClient((request) async {
        if (request.url.path == '/x/passport-login/web/qrcode/poll') {
          return _jsonResponse({
            'code': 0,
            'data': {
              'url':
                  'https://passport.biligame.com/x/passport-login/web/'
                  'crossDomain?SESSDATA=sess-from-url&bili_jct=jct-from-url'
                  '&DedeUserID=321&ac_time_value=ac-from-url',
              'code': 0,
            },
          });
        }
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(_loggedInNav(mid: 321, uname: 'URL用户'));
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final result = await auth.pollQrCode('key-url');
      expect(result.isSuccess, isTrue);
      expect(auth.credential?.sessdata, 'sess-from-url');
      expect(auth.credential?.biliJct, 'jct-from-url');
      expect(auth.credential?.dedeUserId, '321');
      expect(auth.credential?.acTimeValue, 'ac-from-url');
    });

    test('pollQrCode 成功但 nav 校验失败时不保存凭据', () async {
      final memory = _MemorySecure();
      final mock = MockClient((request) async {
        if (request.url.path == '/x/passport-login/web/qrcode/poll') {
          return _jsonResponse(
            {
              'code': 0,
              'data': {'code': 0, 'message': '', 'url': ''},
            },
            headers: {
              'set-cookie': 'SESSDATA=bad-cookie; Path=/, bili_jct=jct; Path=/',
            },
          );
        }
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(_notLoggedInNav());
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      await expectLater(
        auth.pollQrCode('key-bad'),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.notLoggedIn,
          ),
        ),
      );
      expect(memory.values, isEmpty);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.credential, isNull);
    });
  });

  group('Cookie 登录', () {
    test('校验成功后保存凭据并更新当前用户', () async {
      final memory = _MemorySecure();
      await memory.createStore().save(_oldCredential);
      http.Request? navRequest;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navRequest = request;
          final cookie = request.headers['cookie'] ?? '';
          if (cookie.contains('SESSDATA=valid_session')) {
            return _jsonResponse(_loggedInNav(mid: 777, uname: 'UP主'));
          }
          return _jsonResponse(_notLoggedInNav());
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final user = await auth.loginWithCookie(
        'Cookie: SESSDATA=valid_session; bili_jct=valid_jct; DedeUserID=777',
      );
      expect(user.mid, 777);
      expect(user.uname, 'UP主');
      expect(user.isLogin, isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser?.mid, 777);
      expect(auth.credential?.sessdata, 'valid_session');
      expect(auth.credential?.biliJct, 'valid_jct');
      expect(memory.readCredential()?.sessdata, 'valid_session');
      expect(memory.readCredential()?.dedeUserId, '777');
      final cookie = navRequest!.headers['cookie'] ?? '';
      expect(cookie, contains('SESSDATA=valid_session'));
      expect(cookie, contains('bili_jct=valid_jct'));
      expect(auth.client.wbiKeys?.imgKey, _imgKey);
    });

    test('校验失败保持原有凭据与登录态不变（回滚语义）', () async {
      final memory = _MemorySecure();
      await memory.createStore().save(_oldCredential);
      var navCalls = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navCalls++;
          final cookie = request.headers['cookie'] ?? '';
          if (cookie.contains('SESSDATA=old_session')) {
            return _jsonResponse(_loggedInNav(mid: 100, uname: '旧用户'));
          }
          return _jsonResponse(_notLoggedInNav());
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      expect(await auth.restoreSession(), isNotNull);
      expect(auth.currentUser?.uname, '旧用户');
      final callsAfterRestore = navCalls;

      await expectLater(
        auth.loginWithCookie('SESSDATA=new_bad; bili_jct=new_jct'),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.notLoggedIn,
          ),
        ),
      );
      expect(navCalls, callsAfterRestore + 1);
      expect(memory.readCredential()?.sessdata, 'old_session');
      expect(memory.readCredential()?.biliJct, 'old_jct');
      expect(auth.credential?.sessdata, 'old_session');
      expect(auth.currentUser?.uname, '旧用户');
      expect(auth.isLoggedIn, isTrue);

      final logText = ErrorLog.instance.entries
          .map((entry) => entry.message)
          .join('\n');
      expect(logText, isNot(contains('new_bad')));
    });

    test('格式错误时不发起请求也不覆盖原有凭据', () async {
      final memory = _MemorySecure();
      await memory.createStore().save(_oldCredential);
      var navCalls = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navCalls++;
          return _jsonResponse(_loggedInNav(mid: 100, uname: '旧用户'));
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);
      await auth.restoreSession();
      final callsBefore = navCalls;

      await expectLater(
        auth.loginWithCookie('not a cookie'),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.invalidInput,
          ),
        ),
      );
      await expectLater(
        auth.loginWithCookie('bili_jct=only'),
        throwsA(isA<BiliException>()),
      );
      expect(navCalls, callsBefore);
      expect(memory.readCredential()?.sessdata, 'old_session');
      expect(auth.credential?.sessdata, 'old_session');
      expect(auth.isLoggedIn, isTrue);
    });

    test('loginWithCookies 使用字典凭据校验并保存', () async {
      final memory = _MemorySecure();
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          final cookie = request.headers['cookie'] ?? '';
          if (cookie.contains('SESSDATA=web_session')) {
            return _jsonResponse(_loggedInNav(mid: 888, uname: '网页用户'));
          }
          return _jsonResponse(_notLoggedInNav());
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final user = await auth.loginWithCookies({
        'SESSDATA': 'web_session',
        'bili_jct': 'web_jct',
        'DedeUserID': '888',
        'buvid3': 'web_b3',
      });
      expect(user.mid, 888);
      expect(user.uname, '网页用户');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.credential?.sessdata, 'web_session');
      expect(auth.credential?.biliJct, 'web_jct');
      expect(memory.readCredential()?.sessdata, 'web_session');
      expect(memory.readCredential()?.buvid3, 'web_b3');
    });

    test('loginWithCookies 缺少 SESSDATA 时抛出 notLoggedIn 且不保存', () async {
      final memory = _MemorySecure();
      final mock = MockClient(
        (request) async => http.Response('not found', 404),
      );
      final auth = _createAuth(mock, memory);

      await expectLater(
        auth.loginWithCookies({'bili_jct': 'only'}),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.notLoggedIn,
          ),
        ),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(memory.readCredential(), isNull);
    });
  });

  group('会话恢复与刷新', () {
    test('restoreSession 无保存凭据时返回 null', () async {
      final memory = _MemorySecure();
      var requests = 0;
      final mock = MockClient((request) async {
        requests++;
        return _jsonResponse(_notLoggedInNav());
      });
      final auth = _createAuth(mock, memory);

      expect(await auth.restoreSession(), isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.credential, isNull);
      expect(auth.currentUser, isNull);
      expect(requests, 0);
    });

    test('restoreSession 校验成功时恢复用户与 WBI 密钥', () async {
      final memory = _MemorySecure();
      await memory.createStore().save(_oldCredential);
      http.Request? navRequest;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navRequest = request;
          return _jsonResponse(
            _loggedInNav(
              mid: 100,
              uname: '恢复用户',
              face: 'https://i0.hdslb.com/restore.jpg',
              vipStatus: 0,
            ),
          );
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final credential = await auth.restoreSession();
      expect(credential?.sessdata, 'old_session');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser?.mid, 100);
      expect(auth.currentUser?.uname, '恢复用户');
      expect(auth.currentUser?.face, 'https://i0.hdslb.com/restore.jpg');
      expect(auth.currentUser?.vipStatus, 0);
      expect(auth.currentUser?.isVip, isFalse);
      expect(auth.client.wbiKeys?.imgKey, _imgKey);
      expect(auth.client.wbiKeys?.subKey, _subKey);
      expect(navRequest?.headers['cookie'], contains('SESSDATA=old_session'));
    });

    test('restoreSession 登录失效且无 ac_time_value 时清除凭据', () async {
      final memory = _MemorySecure();
      await memory.createStore().save(_oldCredential);
      var navCalls = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navCalls++;
          return _jsonResponse(_notLoggedInNav());
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      expect(await auth.restoreSession(), isNull);
      expect(navCalls, 1);
      expect(memory.values, isEmpty);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.currentUser, isNull);
    });

    test('restoreSession 登录失效时检查刷新，无需刷新则清除凭据', () async {
      final memory = _MemorySecure();
      const saved = BiliCredential(
        sessdata: 'expired_session',
        biliJct: 'expired_jct',
        acTimeValue: 'ac-value',
      );
      await memory.createStore().save(saved);
      http.Request? infoRequest;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(_notLoggedInNav());
        }
        if (request.url.path == '/x/passport-login/web/cookie/info') {
          infoRequest = request;
          return _jsonResponse({
            'code': 0,
            'data': {'refresh': false, 'timestamp': 1700000000000},
          });
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      expect(await auth.restoreSession(), isNull);
      expect(infoRequest, isNotNull);
      expect(infoRequest!.url.host, 'passport.bilibili.com');
      expect(infoRequest!.url.queryParameters['csrf'], 'expired_jct');
      expect(infoRequest!.headers['cookie'], contains('SESSDATA=expired_session'));
      expect(memory.values, isEmpty);
      expect(auth.isLoggedIn, isFalse);
    });

    test('restoreSession 基于 ac_time_value 完成刷新并保存新凭据', () async {
      final memory = _MemorySecure();
      const saved = BiliCredential(
        sessdata: 'old_session',
        biliJct: 'old_jct',
        dedeUserId: '100',
        buvid3: 'kept_buvid3',
        acTimeValue: 'ac-value',
        refreshToken: 'old_refresh_token',
      );
      await memory.createStore().save(saved);
      const timestamp = 1700000000000;
      final expectedCorrespond = md5
          .convert(utf8.encode('${timestamp}ac-value'))
          .toString();

      http.Request? refreshRequest;
      http.Request? confirmRequest;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          final cookie = request.headers['cookie'] ?? '';
          if (cookie.contains('SESSDATA=new%2Csession')) {
            return _jsonResponse(_loggedInNav(mid: 9001, uname: '刷新用户'));
          }
          return _jsonResponse(_notLoggedInNav());
        }
        if (request.url.path == '/x/passport-login/web/cookie/info') {
          return _jsonResponse({
            'code': 0,
            'data': {'refresh': true, 'timestamp': timestamp},
          });
        }
        if (request.url.path == '/correspond/1/$expectedCorrespond') {
          return http.Response(
            '<html><body><div id="1-name">csrf-token-xyz</div></body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        if (request.url.path == '/x/passport-login/web/cookie/refresh') {
          refreshRequest = request;
          return _jsonResponse(
            {
              'code': 0,
              'data': {
                'status': 0,
                'message': '',
                'refresh_token': 'new_refresh_token',
              },
            },
            headers: {
              'set-cookie':
                  'SESSDATA=new%2Csession; Path=/, bili_jct=new_jct; Path=/, '
                  'DedeUserID=9001; Path=/, ac_time_value=new_ac; Path=/',
            },
          );
        }
        if (request.url.path == '/x/passport-login/web/confirm/refresh') {
          confirmRequest = request;
          return _jsonResponse({'code': 0, 'data': {}});
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final refreshed = await auth.restoreSession();
      expect(refreshed, isNotNull);
      expect(refreshed!.sessdata, 'new%2Csession');
      expect(refreshed.biliJct, 'new_jct');
      expect(refreshed.dedeUserId, '9001');
      expect(refreshed.acTimeValue, 'new_ac');
      expect(refreshed.refreshToken, 'new_refresh_token');
      expect(refreshed.buvid3, 'kept_buvid3');

      expect(refreshRequest, isNotNull);
      final refreshQuery = refreshRequest!.url.queryParameters;
      expect(refreshQuery['csrf'], 'old_jct');
      expect(refreshQuery['refresh_csrf'], 'csrf-token-xyz');
      expect(refreshQuery['refresh_token'], 'old_refresh_token');
      expect(refreshQuery['source'], isNotEmpty);
      expect(refreshQuery['web_location'], '333.1007');

      expect(confirmRequest, isNotNull);
      expect(confirmRequest!.url.queryParameters['csrf'], 'new_jct');
      expect(
        confirmRequest!.url.queryParameters['refresh_token'],
        'old_refresh_token',
      );

      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser?.mid, 9001);
      expect(auth.currentUser?.uname, '刷新用户');
      expect(auth.client.wbiKeys?.imgKey, _imgKey);
      expect(memory.readCredential()?.sessdata, 'new%2Csession');
      expect(memory.readCredential()?.refreshToken, 'new_refresh_token');
    });

    test('restoreSession 刷新失败时清除失效凭据', () async {
      final memory = _MemorySecure();
      const saved = BiliCredential(
        sessdata: 'expired_session',
        biliJct: 'expired_jct',
        acTimeValue: 'ac-value',
        refreshToken: 'refresh-token',
      );
      await memory.createStore().save(saved);
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(_notLoggedInNav());
        }
        if (request.url.path == '/x/passport-login/web/cookie/info') {
          return _jsonResponse({
            'code': 0,
            'data': {'refresh': true, 'timestamp': 1700000000000},
          });
        }
        if (request.url.path.startsWith('/correspond/1/')) {
          return http.Response(
            '<div id="1-name">csrf-token</div>',
            200,
          );
        }
        if (request.url.path == '/x/passport-login/web/cookie/refresh') {
          return _jsonResponse({'code': -101, 'message': '刷新失败'});
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      expect(await auth.restoreSession(), isNull);
      expect(memory.values, isEmpty);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.credential, isNull);
      expect(auth.currentUser, isNull);
    });
  });

  group('verifyCredential 与 logout', () {
    test('verifyCredential 映射 nav 用户信息并更新 WBI 密钥', () async {
      final memory = _MemorySecure();
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(
            _loggedInNav(
              mid: 555,
              uname: '验证用户',
              face: 'https://i0.hdslb.com/verify.jpg',
              vipStatus: 1,
            ),
          );
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);

      final user = await auth.verifyCredential(
        const BiliCredential(sessdata: 'sess', biliJct: 'jct'),
      );
      expect(user.mid, 555);
      expect(user.uname, '验证用户');
      expect(user.face, 'https://i0.hdslb.com/verify.jpg');
      expect(user.isLogin, isTrue);
      expect(user.vipStatus, 1);
      expect(user.isVip, isTrue);
      expect(auth.client.wbiKeys?.imgKey, _imgKey);
      expect(auth.client.wbiKeys?.subKey, _subKey);
    });

    test('verifyCredential 失败抛出 notLoggedIn 且不泄露凭据', () async {
      final memory = _MemorySecure();
      final mock = MockClient((request) async {
        return _jsonResponse(_notLoggedInNav());
      });
      final auth = _createAuth(mock, memory);

      await expectLater(
        auth.verifyCredential(
          const BiliCredential(sessdata: 'SECRET_SESS_VALUE'),
        ),
        throwsA(
          isA<BiliException>()
              .having((error) => error.type, 'type', BiliErrorType.notLoggedIn)
              .having((error) => error.message, 'message', isNotEmpty),
        ),
      );
      final logText = ErrorLog.instance.entries
          .map((entry) => '${entry.message}\n${entry.stack ?? ''}')
          .join('\n');
      expect(logText, isNot(contains('SECRET_SESS_VALUE')));

      await expectLater(
        auth.verifyCredential(const BiliCredential()),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.notLoggedIn,
          ),
        ),
      );
    });

    test('logout 清除内存状态与安全存储', () async {
      final memory = _MemorySecure();
      await memory.createStore().save(_oldCredential);
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(_loggedInNav(mid: 100, uname: '旧用户'));
        }
        return http.Response('not found', 404);
      });
      final auth = _createAuth(mock, memory);
      await auth.restoreSession();
      expect(auth.isLoggedIn, isTrue);

      await auth.logout();
      expect(auth.isLoggedIn, isFalse);
      expect(auth.credential, isNull);
      expect(auth.currentUser, isNull);
      expect(memory.values, isEmpty);
    });
  });
}

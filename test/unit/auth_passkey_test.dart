import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/passkey_service.dart';
import 'package:home_assist_mobile/core/token_storage.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/models/auth_models.dart';

class _FakePasskeyClient implements PasskeyClient {
  int registerCalls = 0;
  int authCalls = 0;

  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> options) async {
    registerCalls++;
    return {
      'id': 'cred-id-1',
      'rawId': 'cred-id-1',
      'type': 'public-key',
      'response': {
        'clientDataJSON': 'e30',
        'attestationObject': 'o2NmbXRkbm9uZQ',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> authenticate(
    Map<String, dynamic> options,
  ) async {
    authCalls++;
    return {
      'id': 'cred-id-1',
      'rawId': 'cred-id-1',
      'type': 'public-key',
      'response': {
        'clientDataJSON': 'e30',
        'authenticatorData': 'AAAA',
        'signature': 'BBBB',
      },
    };
  }
}

class _FakeAuthApiClient extends HomeAssistApiClient {
  _FakeAuthApiClient() : super(baseUrl: 'http://127.0.0.1:8000');

  int passkeyCount = 0;
  String? deletedPasskeyId;

  UserModel _user() => UserModel(
    id: 'u1',
    email: 'owner@example.com',
    displayName: 'Owner',
    hasPassword: true,
    passkeyCount: passkeyCount,
    createdAt: DateTime.utc(2026, 12, 10),
  );

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    return AuthSession(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      expiresIn: 3600,
      user: _user(),
    );
  }

  @override
  Future<PasskeyOptions> getPasskeyRegisterOptions() async {
    return const PasskeyOptions(
      challengeId: 'reg-chal-1',
      options: {
        'challenge': 'abc',
        'rp': {'id': 'localhost', 'name': 'Hub'},
      },
    );
  }

  @override
  Future<PasskeyCredentialModel> verifyPasskeyRegister({
    required String challengeId,
    required Map<String, dynamic> credential,
    String? deviceName,
    List<String> transports = const [],
  }) async {
    passkeyCount += 1;
    return PasskeyCredentialModel(
      id: 'pk-1',
      credentialId: 'cred-id-1',
      deviceName: deviceName,
      transports: const ['internal'],
      signCount: 0,
      createdAt: DateTime.utc(2026, 12, 10),
      lastUsedAt: null,
    );
  }

  @override
  Future<PasskeyOptions> getPasskeyLoginOptions({String? email}) async {
    return const PasskeyOptions(
      challengeId: 'login-chal-1',
      options: {'challenge': 'def', 'rpId': 'localhost'},
    );
  }

  @override
  Future<AuthSession> verifyPasskeyLogin({
    required String challengeId,
    required Map<String, dynamic> credential,
  }) async {
    return AuthSession(
      accessToken: 'pk-access-1',
      refreshToken: 'pk-refresh-1',
      expiresIn: 3600,
      user: _user(),
    );
  }

  @override
  Future<UserModel> me() async => _user();

  @override
  Future<void> deletePasskey(String passkeyId) async {
    deletedPasskeyId = passkeyId;
    if (passkeyCount > 0) passkeyCount -= 1;
  }
}

void main() {
  group('AuthController passkey flows & error formatting', () {
    test(
      'registers passkey, signs in with passkey, and deletes passkey',
      () async {
        final api = _FakeAuthApiClient();
        final storage = InMemoryTokenStorage();
        final passkeyClient = _FakePasskeyClient();
        final controller = AuthController(
          apiClient: api,
          tokenStorage: storage,
          passkeyClient: passkeyClient,
        );

        // Sign in with password first and register a passkey
        await controller.login(email: 'owner@example.com', password: 'secret');
        expect(controller.state.isAuthenticated, isTrue);

        final saved = await controller.registerPasskey(
          deviceName: 'Galaxy S24',
        );
        expect(passkeyClient.registerCalls, 1);
        expect(saved.deviceName, 'Galaxy S24');
        expect(controller.state.session?.user.passkeyCount, 1);

        // Logout and sign back in using Passkey
        await controller.logout();
        expect(controller.state.isAuthenticated, isFalse);

        await controller.loginWithPasskey(email: 'owner@example.com');
        expect(passkeyClient.authCalls, 1);
        expect(controller.state.isAuthenticated, isTrue);
        expect(await storage.getAccessToken(), 'pk-access-1');

        // Delete passkey updates user passkeyCount
        await controller.deletePasskey('pk-1');
        expect(api.deletedPasskeyId, 'pk-1');
        expect(controller.state.session?.user.passkeyCount, 0);
      },
    );

    test('formatApiError extracts FastAPI detail from DioException', () {
      final req = RequestOptions(path: '/api/v1/auth/passkeys/register/verify');
      final err = DioException(
        requestOptions: req,
        response: Response<Map<String, dynamic>>(
          requestOptions: req,
          statusCode: 400,
          data: {'detail': 'Unexpected client data origin'},
        ),
      );
      expect(formatApiError(err), 'Unexpected client data origin');
      expect(
        formatApiError(const PasskeyFriendlyException('Cancelled')),
        'Cancelled',
      );
    });
  });
}

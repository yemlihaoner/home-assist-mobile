import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/passkey_service.dart';
import 'package:home_assist_mobile/core/token_storage.dart';
import 'package:home_assist_mobile/models/auth_models.dart';

final tokenStorageProvider = Provider<TokenStorage>(
  (ref) => SecureTokenStorage(),
);

final passkeyClientProvider = Provider<PasskeyClient>(
  (ref) => NativePasskeyClient(),
);

final hubBaseUrlProvider = StateProvider<String>(
  // Defaults to 127.0.0.1:8000 (works on Samsung Android via `adb reverse tcp:8000 tcp:8000`),
  // or override with `--dart-define=HOME_ASSIST_HUB_URL=http://<mac-lan-ip>:8000`
  (ref) => const String.fromEnvironment(
    'HOME_ASSIST_HUB_URL',
    defaultValue: 'http://127.0.0.1:8000',
  ),
);

final apiClientProvider = Provider<HomeAssistApiClient>((ref) {
  final baseUrl = ref.watch(hubBaseUrlProvider);
  return HomeAssistApiClient(baseUrl: baseUrl);
});

class AuthState {
  const AuthState({this.session, this.isLoading = false, this.error});

  final AuthSession? session;
  final bool isLoading;
  final String? error;

  bool get isAuthenticated => session != null;

  AuthState copyWith({
    AuthSession? session,
    bool? isLoading,
    String? error,
    bool clearSession = false,
    bool clearError = false,
  }) {
    return AuthState(
      session: clearSession ? null : (session ?? this.session),
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class AuthController extends StateNotifier<AuthState> {
  AuthController({
    required HomeAssistApiClient apiClient,
    required TokenStorage tokenStorage,
    PasskeyClient? passkeyClient,
  }) : _apiClient = apiClient,
       _tokenStorage = tokenStorage,
       _passkeyClient = passkeyClient ?? NativePasskeyClient(),
       super(const AuthState());

  final HomeAssistApiClient _apiClient;
  final TokenStorage _tokenStorage;
  final PasskeyClient _passkeyClient;

  Future<void> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final session = await _apiClient.register(
        email: email,
        password: password,
        displayName: displayName,
      );
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(session: session);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: formatApiError(e));
    }
  }

  Future<void> login({required String email, required String password}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final session = await _apiClient.login(email: email, password: password);
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(session: session);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: formatApiError(e));
    }
  }

  Future<void> restoreSession() async {
    final refreshToken = await _tokenStorage.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final session = await _apiClient.refresh(refreshToken);
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(session: session);
    } catch (_) {
      await _tokenStorage.clear();
      state = const AuthState();
    }
  }

  Future<void> loginWithPasskey({String? email}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final options = await _apiClient.getPasskeyLoginOptions(email: email);
      final credential = await _passkeyClient.authenticate(options.options);
      final session = await _apiClient.verifyPasskeyLogin(
        challengeId: options.challengeId,
        credential: credential,
      );
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(session: session);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: formatApiError(e));
    }
  }

  Future<PasskeyCredentialModel> registerPasskey({String? deviceName}) async {
    final token = state.session?.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Sign in first before registering a passkey.');
    }
    _apiClient.setAccessToken(token);
    final options = await _apiClient.getPasskeyRegisterOptions();
    final credential = await _passkeyClient.register(options.options);
    final saved = await _apiClient.verifyPasskeyRegister(
      challengeId: options.challengeId,
      credential: credential,
      deviceName: deviceName,
    );
    await _refreshCurrentUser();
    return saved;
  }

  Future<List<PasskeyCredentialModel>> listPasskeys() async {
    final token = state.session?.accessToken;
    if (token != null && token.isNotEmpty) {
      _apiClient.setAccessToken(token);
    }
    return _apiClient.listPasskeys();
  }

  Future<void> deletePasskey(String passkeyId) async {
    final token = state.session?.accessToken;
    if (token != null && token.isNotEmpty) {
      _apiClient.setAccessToken(token);
    }
    await _apiClient.deletePasskey(passkeyId);
    await _refreshCurrentUser();
  }

  Future<void> _refreshCurrentUser() async {
    final current = state.session;
    if (current == null) return;
    try {
      final updatedUser = await _apiClient.me();
      state = state.copyWith(
        session: AuthSession(
          accessToken: current.accessToken,
          refreshToken: current.refreshToken,
          expiresIn: current.expiresIn,
          user: updatedUser,
        ),
      );
    } catch (_) {
      // Keep current session if /me refresh fails transiently
    }
  }

  Future<void> logout() async {
    await _tokenStorage.clear();
    _apiClient.setAccessToken(null);
    state = const AuthState();
  }
}

final authControllerProvider = StateNotifierProvider<AuthController, AuthState>(
  (ref) {
    return AuthController(
      apiClient: ref.watch(apiClientProvider),
      tokenStorage: ref.watch(tokenStorageProvider),
      passkeyClient: ref.watch(passkeyClientProvider),
    );
  },
);

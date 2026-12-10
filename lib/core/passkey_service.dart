import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

class PasskeyFriendlyException implements Exception {
  const PasskeyFriendlyException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Abstract platform Passkey client (enables mocking in widget/unit tests).
abstract class PasskeyClient {
  Future<Map<String, dynamic>> register(Map<String, dynamic> options);
  Future<Map<String, dynamic>> authenticate(Map<String, dynamic> options);
}

class NativePasskeyClient implements PasskeyClient {
  NativePasskeyClient({PasskeyAuthenticator? authenticator})
    : _authenticator = authenticator ?? PasskeyAuthenticator();

  final PasskeyAuthenticator _authenticator;

  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> options) async {
    final request = RegisterRequestType.fromJson(options);
    try {
      final response = await _authenticator.register(request);
      return response.toJson();
    } on PasskeyAuthCancelledException {
      throw const PasskeyFriendlyException(
        'Passkey registration was cancelled.',
      );
    } on DomainNotAssociatedException catch (e) {
      throw PasskeyFriendlyException(
        'Passkey domain "${request.relyingParty.id}" is not associated with this app. '
        'Native Android/iOS Passkeys require an HTTPS domain (e.g. Cloudflare Tunnel) '
        'serving /.well-known/assetlinks.json or apple-app-site-association.'
        '${e.message != null ? ' (${e.message})' : ''}',
      );
    } on ExcludeCredentialsCanNotBeRegisteredException {
      throw const PasskeyFriendlyException(
        'A passkey for this device is already registered on this account.',
      );
    } on DeviceNotSupportedException {
      throw const PasskeyFriendlyException(
        'Passkeys are not supported on this device.',
      );
    } on PasskeyUnsupportedException catch (e) {
      throw PasskeyFriendlyException(
        'Passkeys are unavailable on this device${e.message != null ? ': ${e.message}' : '.'}',
      );
    } on MissingGoogleSignInException {
      throw const PasskeyFriendlyException(
        'Sign in to a Google account / passkey provider on Android to create a passkey.',
      );
    } on SyncAccountNotAvailableException {
      throw const PasskeyFriendlyException(
        'No passkey sync account is available on this device.',
      );
    }
  }

  @override
  Future<Map<String, dynamic>> authenticate(
    Map<String, dynamic> options,
  ) async {
    final request = AuthenticateRequestType.fromJson(
      options,
      mediation: MediationType.Optional,
      preferImmediatelyAvailableCredentials: false,
    );
    try {
      final response = await _authenticator.authenticate(request);
      return response.toJson();
    } on PasskeyAuthCancelledException {
      throw const PasskeyFriendlyException('Passkey sign-in was cancelled.');
    } on NoCredentialsAvailableException {
      throw const PasskeyFriendlyException(
        'No saved passkey was found on this device for this hub.',
      );
    } on DomainNotAssociatedException catch (e) {
      throw PasskeyFriendlyException(
        'Passkey domain "${request.relyingPartyId}" is not associated with this app. '
        'Native Android/iOS Passkeys require an HTTPS domain serving '
        '/.well-known/assetlinks.json or apple-app-site-association.'
        '${e.message != null ? ' (${e.message})' : ''}',
      );
    } on DeviceNotSupportedException {
      throw const PasskeyFriendlyException(
        'Passkeys are not supported on this device.',
      );
    } on PasskeyUnsupportedException catch (e) {
      throw PasskeyFriendlyException(
        'Passkeys are unavailable on this device${e.message != null ? ': ${e.message}' : '.'}',
      );
    }
  }
}

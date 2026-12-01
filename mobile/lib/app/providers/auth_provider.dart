import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/google_auth_service.dart';
import '../services/maps_api_service.dart';
import '../services/apple_auth_service.dart';
import '../services/secure_vault_service.dart';
import '../utils/validators.dart';

class AuthProvider extends ChangeNotifier {
  AuthProvider({
    AuthService? authService,
    GoogleAuthService? googleAuthService,
    AppleAuthService? appleAuthService,
    SecureVaultService? vault,
  })  : _authService = authService ?? AuthService(),
        _googleAuthService = googleAuthService ?? GoogleAuthService(),
        _appleAuthService = appleAuthService ?? AppleAuthService(),
        _vault = vault ?? SecureVaultService.instance {
    ApiService.onUnauthorized = handleUnauthorized;
  }

  final AuthService _authService;
  final GoogleAuthService _googleAuthService;
  final AppleAuthService _appleAuthService;
  final SecureVaultService _vault;

  User? _user;
  String? _tokenValue;
  String? get _token => _tokenValue;

  /// Every session change also updates the Maps client, which calls the
  /// authenticated /api/maps endpoints from widgets that have no provider.
  set _token(String? value) {
    _tokenValue = value;
    MapsApiService.authToken = value;
  }
  String? _errorMessage;
  bool _isLoading = false;
  bool _isBootstrapping = true;
  bool _hasSeenFeatureTour = true;
  bool _hasVerifiedGoogleMaps = false;
  bool _hasCompletedOnboarding = false;

  User? get user => _user;
  String? get token => _token;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _isLoading;
  bool get isBootstrapping => _isBootstrapping;
  bool get isLoggedIn => _user != null && _token != null;
  bool get hasSeenFeatureTour => _hasSeenFeatureTour;
  bool get hasVerifiedGoogleMaps => _hasVerifiedGoogleMaps;
  bool get hasCompletedOnboarding => _hasCompletedOnboarding;
  /// Studio location confirmed via Google Maps: the server's flag (works on
  /// any device), or this device's record of a Google Maps pick made before
  /// the server tracked it.
  bool get isLocationVerified {
    final u = _user;
    if (u == null || !u.hasVerifiedLocation) return false;
    return u.locationVerified || _hasVerifiedGoogleMaps;
  }

  /// Legacy users (no Google Maps location) must update it in Profile.
  bool get needsLocationUpdate => isLoggedIn && !isLocationVerified;

  Future<void> completeOnboarding() async {
    _hasCompletedOnboarding = true;
    notifyListeners();
    if (_user != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('has_completed_onboarding_${_user!.id}', true);
    }
  }

  Future<void> completeFeatureTour() async {
    _hasSeenFeatureTour = true;
    notifyListeners();
    if (_user != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('has_seen_features_tour_${_user!.id}', true);
    }
  }

  @visibleForTesting
  void setUserForTesting(User user, [String token = 'test_token', bool hasSeenTour = true, bool hasVerifiedGoogleMaps = true]) {
    _user = user;
    _token = token;
    _hasSeenFeatureTour = hasSeenTour;
    _hasVerifiedGoogleMaps = hasVerifiedGoogleMaps;
    _isBootstrapping = false;
    notifyListeners();
  }

  Future<void> bootstrap() async {
    try {
      // 1. One-time seamless migration of any existing unencrypted SharedPreferences data
      final prefs = await SharedPreferences.getInstance();
      await _vault.migrateLegacyStorage(prefs);

      // 2. Read from hardware-encrypted secure vault
      final storedToken = await _vault.readToken();
      final storedUser = await _vault.readUser();
      final tokenIsUsable = storedToken != null &&
          storedToken.isNotEmpty &&
          !_isTokenExpired(storedToken);

      // 3. Immediately restore cached session so UI doesn't flicker or wait
      if (tokenIsUsable) {
        _token = storedToken;
        _user = storedUser;

        if (_user != null) {
          if (_user!.logoUrl.isEmpty) {
            final storedLogo = await _vault.readStudioLogo(_user!.id);
            if (storedLogo != null && storedLogo.isNotEmpty) {
              _user = _user!.copyWith(logoUrl: storedLogo);
            }
          }
          _hasSeenFeatureTour = prefs.getBool('has_seen_features_tour_${_user!.id}') ?? true;
          _hasVerifiedGoogleMaps = prefs.getBool('has_verified_google_maps_${_user!.id}') ?? false;
          _hasCompletedOnboarding = prefs.getBool('has_completed_onboarding_${_user!.id}') ?? _user!.hasBasicProfileFilled;
        }
      }

      _isBootstrapping = false;
      notifyListeners();

      // 4. Fetch fresh profile in background without logging user out if server is sleeping
      if (tokenIsUsable) {
        try {
          final authResult = await _authService.me(storedToken);
          _user = authResult.user;
          // If server issued a refreshed token, persist it so EventsProvider
          // keeps the same token reference and the guard on line 771 does not
          // abort the reload on the next launch.
          if (authResult.token != storedToken) {
            _token = authResult.token;
            await _vault.writeToken(authResult.token);
          }
          _hasVerifiedGoogleMaps = prefs.getBool('has_verified_google_maps_${authResult.user.id}') ?? false;
          await _vault.writeUser(authResult.user);
          if (authResult.user.logoUrl.isNotEmpty) {
            await _vault.writeStudioLogo(authResult.user.id, authResult.user.logoUrl);
          }
          notifyListeners();
        } on ApiException catch (error) {
          if (error.statusCode == 401) {
            await _clearSession();
            notifyListeners();
          }
        } catch (_) {
          // Retain cached user session if offline or cold starting
        }
      }

      if (!tokenIsUsable && storedToken != null && storedToken.isNotEmpty) {
        await _clearSession();
        notifyListeners();
      }
    } catch (_) {
      _isBootstrapping = false;
      notifyListeners();
    }
  }

  Future<bool> checkUsername(String username) async {
    try {
      final res = await _authService.checkUsername(username);
      return res['available'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> login({required String identifier, required String password}) async {
    return _runAuth(() async {
      final result = await _authService.login(
        identifier: identifier.trim(),
        password: password,
      );
      await _persistSession(result);
    });
  }

  Future<bool> setPassword(String newPassword) async {
    if (_token == null || _token!.isEmpty) return false;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updatedUser = await _authService.setPassword(
        token: _token!,
        newPassword: newPassword,
      );
      _user = updatedUser.copyWith(needsPasswordSetup: false);
      await _vault.writeUser(_user!);
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to set password. Please try again.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> signInWithGoogle() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final googleResult = await _googleAuthService.signIn();
      if (googleResult == null) {
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final result = await _authService.loginWithGoogle(
        idToken: googleResult.idToken,
        accessToken: googleResult.accessToken,
      );

      await _persistSession(result);
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } on GoogleAuthException catch (error) {
      debugPrint('Google sign-in error: ${error.message}');
      _errorMessage = error.message;
      return false;
    } catch (error, stackTrace) {
      debugPrint('Google sign-in error: $error\n$stackTrace');
      _errorMessage = kDebugMode
          ? 'Google sign-in could not be completed: $error'
          : 'Google sign-in could not be completed. Please try again.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> signInWithApple() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final appleResult = await _appleAuthService.signIn();
      if (appleResult == null) {
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final result = await _authService.loginWithApple(
        identityToken: appleResult.identityToken,
        userIdentifier: appleResult.userIdentifier,
        email: appleResult.email,
        fullName: appleResult.fullName,
      );

      await _persistSession(result);
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } on AppleAuthException catch (error) {
      debugPrint('Apple sign-in error: ${error.message}');
      _errorMessage = error.message;
      return false;
    } catch (error, stackTrace) {
      debugPrint('Apple sign-in error: $error\n$stackTrace');
      _errorMessage = kDebugMode
          ? 'Apple sign-in could not be completed: $error'
          : 'Apple sign-in could not be completed. Please try again.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> signup({
    required String username,
    required String phone,
    required String password,
  }) async {
    return _runAuth(() async {
      final result = await _authService.signup(
        username: username.trim(),
        phone: Validators.normalizePhone(phone),
        password: password,
      );
      await _persistSession(result);
    });
  }

  Future<Map<String, dynamic>> sendSignupEmailOtp({
    required String username,
    required String email,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final res = await _authService.sendSignupEmailOtp(
        username: username.trim(),
        email: email.trim().toLowerCase(),
      );
      return res;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      rethrow;
    } catch (_) {
      _errorMessage =
          'Unable to send email verification code. Please try again.';
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> verifySignupEmailAndLogin({
    required String username,
    required String email,
    required String password,
    required String otp,
    String? phone,
  }) async {
    return _runAuth(() async {
      final result = await _authService.verifySignupEmailAndLogin(
        username: username.trim(),
        email: email.trim().toLowerCase(),
        password: password,
        otp: otp.trim(),
        phone: phone != null && phone.trim().isNotEmpty
            ? Validators.normalizePhone(phone)
            : null,
      );
      await _persistSession(result);
    });
  }

  Future<Map<String, dynamic>> sendSignupOtp({
    required String username,
    required String phone,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final normalized = Validators.normalizePhone(phone);
      final res = await _authService.sendSignupOtp(
        username: username.trim(),
        phone: normalized,
      );
      return res;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      rethrow;
    } catch (_) {
      _errorMessage =
          'Unable to send signup verification code. Please try again.';
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> verifySignupAndLogin({
    required String username,
    required String phone,
    required String password,
    required String otp,
  }) async {
    return _runAuth(() async {
      final result = await _authService.verifySignupAndLogin(
        username: username.trim(),
        phone: Validators.normalizePhone(phone),
        password: password,
        otp: otp.trim(),
      );
      await _persistSession(result);
    });
  }

  Future<bool> updateProfile(Map<String, dynamic> fields) async {
    if (_token == null) {
      _errorMessage = 'Please sign in before updating your profile.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _user = await _authService.updateProfile(token: _token!, fields: fields);
      if (_user != null) {
        await _vault.writeUser(_user!);
        if (fields.containsKey('logoUrl')) {
          final newLogo = fields['logoUrl'] as String? ?? '';
          await _vault.writeStudioLogo(_user!.id, newLogo);
        }
        if (fields.containsKey('latitude') && fields['latitude'] != null && fields['latitude'] != 0.0) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('has_verified_google_maps_${_user!.id}', true);
          _hasVerifiedGoogleMaps = true;
        }
      }
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to save your profile.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void setTemporaryLogoUrl(String logoUrl) {
    if (_user != null) {
      _user = _user!.copyWith(logoUrl: logoUrl);
      notifyListeners();
      final user = _user!;
      _vault.writeStudioLogo(user.id, logoUrl);
      _vault.writeUser(user);
    }
  }

  Future<bool> uploadLogo(List<int> bytes, String filename) async {
    if (_token == null) {
      _errorMessage = 'Please sign in before uploading a profile image.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final updatedUser = await _authService.uploadLogo(
        token: _token!,
        bytes: bytes,
        filename: filename,
      );
      _user = updatedUser;
      await _vault.writeUser(updatedUser);
      if (updatedUser.logoUrl.isNotEmpty) {
        await _vault.writeStudioLogo(updatedUser.id, updatedUser.logoUrl);
      }
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to upload your logo to server.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> uploadPaymentQr(List<int> bytes, String filename) async {
    if (_token == null) {
      _errorMessage = 'Please sign in before uploading a payment QR.';
      notifyListeners();
      return false;
    }
    _errorMessage = null;
    try {
      final updatedUser = await _authService.uploadPaymentQr(
        token: _token!,
        bytes: bytes,
        filename: filename,
      );
      _user = updatedUser;
      await _vault.writeUser(updatedUser);
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to upload your payment QR.';
      return false;
    } finally {
      notifyListeners();
    }
  }

  Future<void> logout() async {
    try {
      await _googleAuthService.signOut();
    } catch (_) {}
    await _clearSession();
    notifyListeners();
  }

  Future<Map<String, dynamic>> sendDeleteAccountOtp() async {
    if (_token == null) {
      throw const ApiException('Please sign in to continue.');
    }
    return _authService.sendDeleteAccountOtp(token: _token!);
  }

  Future<String> verifyDeleteAccountOtp(String otp) async {
    if (_token == null) {
      throw const ApiException('Please sign in to continue.');
    }
    final res = await _authService.verifyDeleteAccountOtp(
      token: _token!,
      otp: otp,
    );
    return res['deleteToken'] as String? ?? '';
  }

  Future<bool> deleteAccount({
    String? otp,
    String? deleteToken,
    required String password,
  }) async {
    if (_token == null) {
      _errorMessage = 'Please sign in to delete your account.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _authService.deleteAccount(
        token: _token!,
        otp: otp,
        deleteToken: deleteToken,
        password: password,
      );
      try {
        await _googleAuthService.signOut();
      } catch (_) {}
      await _clearSession();
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to delete account at this time.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Delete account for Apple users by re-authenticating with Apple.
  /// Triggers an Apple Sign-In prompt, verifies the new identity token server-side,
  /// and deletes the account without requiring an email OTP.
  Future<bool> deleteAccountWithApple() async {
    if (_token == null) {
      _errorMessage = 'Please sign in to delete your account.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final appleResult = await _appleAuthService.signIn();
      if (appleResult == null) {
        // User cancelled Apple sign-in
        _errorMessage = null;
        return false;
      }
      await _authService.deleteAccountWithApple(
        token: _token!,
        identityToken: appleResult.identityToken,
        userIdentifier: appleResult.userIdentifier,
        authorizationCode: appleResult.authorizationCode,
      );
      await _clearSession();
      return true;
    } on AppleAuthException catch (error) {
      _errorMessage = error.message;
      return false;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to delete account at this time.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> handleUnauthorized() async {
    if (_token == null && _user == null) return;
    await _clearSession();
    notifyListeners();
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  /// Step 1 – Lookup user by username or email; server sends OTP to email.
  Future<Map<String, dynamic>> forgotPasswordLookup(String identifier) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final res = await _authService.forgotPasswordLookup(identifier.trim());
      return res;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      rethrow;
    } catch (_) {
      _errorMessage = 'Unable to send verification code. Please check your connection.';
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Step 2 – Verify OTP; returns a short-lived resetToken.
  Future<String> forgotPasswordVerifyOtp({
    required String lookupToken,
    required String otp,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final resetToken = await _authService.forgotPasswordVerifyOtp(
        lookupToken: lookupToken,
        otp: otp.trim(),
      );
      return resetToken;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      rethrow;
    } catch (_) {
      _errorMessage = 'Invalid or expired code. Please try again.';
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Step 3 – Set new password.
  Future<bool> resetPassword({
    required String resetToken,
    required String newPassword,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _authService.resetPassword(
        resetToken: resetToken,
        newPassword: newPassword,
      );
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to reset password. Please try again.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ── Legacy wrappers kept for backward compat ──────────────────────────────
  Future<Map<String, dynamic>> verifyForgotPasswordUsername(String username) =>
      forgotPasswordLookup(username);

  Future<Map<String, dynamic>> sendForgotPasswordOtp(String phone) =>
      forgotPasswordLookup(phone);

  Future<String> verifyForgotPasswordOtp({
    required String phone,
    required String otp,
  }) =>
      forgotPasswordVerifyOtp(lookupToken: phone, otp: otp);

  Future<bool> verifyCurrentPassword(String currentPassword) async {
    if (_token == null) {
      _errorMessage = 'Please sign in to verify your password.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final ok = await _authService.verifyCurrentPassword(
        token: _token!,
        currentPassword: currentPassword,
      );
      return ok;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to verify password right now.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (_token == null) {
      _errorMessage = 'Please sign in to change your password.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _authService.changePassword(
        token: _token!,
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to change password right now.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> sendEmailChangeOtp(String newEmail) async {
    if (_token == null) {
      throw const ApiException('Please sign in to change your email.');
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final res = await _authService.sendEmailChangeOtp(
        token: _token!,
        newEmail: newEmail.trim().toLowerCase(),
      );
      return res;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      rethrow;
    } catch (_) {
      _errorMessage = 'Unable to send verification code. Please try again.';
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> verifyEmailChange({
    required String newEmail,
    required String otp,
  }) async {
    if (_token == null) {
      _errorMessage = 'Please sign in to change your email.';
      notifyListeners();
      return false;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final updatedUser = await _authService.verifyEmailChange(
        token: _token!,
        newEmail: newEmail.trim().toLowerCase(),
        otp: otp.trim(),
      );
      _user = updatedUser;
      await _vault.writeUser(updatedUser);
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Unable to verify email code. Please try again.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> _runAuth(Future<void> Function() action) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await action();
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = 'Something went wrong. Please try again.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _persistSession(AuthResult result) async {
    await _vault.writeToken(result.token);
    await _vault.writeUser(result.user);
    if (result.user.logoUrl.isNotEmpty) {
      await _vault.writeStudioLogo(result.user.id, result.user.logoUrl);
    }
    final prefs = await SharedPreferences.getInstance();
    _hasSeenFeatureTour =
        prefs.getBool('has_seen_features_tour_${result.user.id}') ?? false;
    // Any coordinates used to count as verified here, which let legacy
    // (typed/guessed) locations slip through on a fresh login.
    _hasVerifiedGoogleMaps =
        prefs.getBool('has_verified_google_maps_${result.user.id}') ??
        result.user.locationVerified;
    _hasCompletedOnboarding =
        prefs.getBool('has_completed_onboarding_${result.user.id}') ??
        result.user.hasBasicProfileFilled;
    _token = result.token;
    _user = result.user;
  }

  Future<void> _clearSession() async {
    await _vault.clearAllSessionData();
    _token = null;
    _user = null;
    _hasSeenFeatureTour = false;
    _hasVerifiedGoogleMaps = false;
    _hasCompletedOnboarding = false;
  }

  bool _isTokenExpired(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true;
      final normalized = base64Url.normalize(parts[1]);
      final payload =
          jsonDecode(utf8.decode(base64Url.decode(normalized)))
              as Map<String, dynamic>;
      final expiresAt = (payload['exp'] as num?)?.toInt();
      return expiresAt == null ||
          expiresAt <= DateTime.now().millisecondsSinceEpoch ~/ 1000;
    } catch (_) {
      return true;
    }
  }
}

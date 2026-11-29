/// Lifecycle status of the local E2EE cryptographic account.
///
/// State machine transitions:
///   uninitialized → initializing → noAccount | accountReady | error
///   accountReady  → restoring    → accountReady | restoreFailed | error
enum CryptoAccountStatus {
  /// Native Vodozemac engine not yet initialised.
  uninitialized,

  /// Engine is loading / initialising.
  initializing,

  /// Engine ready but no persisted account found for this user+device pair.
  noAccount,

  /// Engine ready and a valid account is loaded in memory.
  accountReady,

  /// Attempting to restore an account from an encrypted pickle.
  restoring,

  /// Restoration failed (bad pickle, wrong key, corruption).
  /// The in-memory account is wiped; storage is NOT automatically deleted.
  restoreFailed,

  /// Unrecoverable internal error.
  error,
}

/// Immutable snapshot of the [CryptoAccountService] lifecycle state.
class CryptoAccountState {
  const CryptoAccountState({
    required this.status,
    this.errorMessage,
    this.curve25519IdentityKey,
    this.ed25519IdentityKey,
  });

  final CryptoAccountStatus status;

  /// Human-readable error detail (never contains key material).
  final String? errorMessage;

  /// Curve25519 public identity key (base64, unpadded) — only set when
  /// [status] is [CryptoAccountStatus.accountReady].
  final String? curve25519IdentityKey;

  /// Ed25519 public identity key (base64, unpadded) — only set when
  /// [status] is [CryptoAccountStatus.accountReady].
  final String? ed25519IdentityKey;

  /// Convenience: account is usable.
  bool get isReady => status == CryptoAccountStatus.accountReady;

  /// Convenience: an operation is in flight.
  bool get isBusy =>
      status == CryptoAccountStatus.initializing ||
      status == CryptoAccountStatus.restoring;

  CryptoAccountState copyWith({
    CryptoAccountStatus? status,
    String? errorMessage,
    String? curve25519IdentityKey,
    String? ed25519IdentityKey,
  }) {
    return CryptoAccountState(
      status: status ?? this.status,
      errorMessage: errorMessage ?? this.errorMessage,
      curve25519IdentityKey:
          curve25519IdentityKey ?? this.curve25519IdentityKey,
      ed25519IdentityKey: ed25519IdentityKey ?? this.ed25519IdentityKey,
    );
  }

  @override
  String toString() =>
      'CryptoAccountState(status: $status, curve25519: $curve25519IdentityKey)';
}

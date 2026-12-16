import 'dart:async';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/session/models.dart';

/// Holds one ERP's tokens and renews them single-flight.
///
/// Spokes: rotate the refresh token (POST /auth/refresh); if that fails and the
/// login is central, sign in again silently through the SSO handover.
/// Control plane: re-exchange the central session (no refresh tokens there).
class ErpAuthHandler implements AuthHandler {
  ErpAuthHandler({
    required this.target,
    required ErpAuth auth,
    required this.renewer,
    required this.onChanged,
    required this.onLost,
  }) : _auth = auth;

  final ErpTarget target;

  /// Produces new credentials from the current ones (refresh / handover / exchange);
  /// returns null when the login is over.  Throws [ApiException] when offline.
  final Future<ErpAuth?> Function(ErpAuth current) renewer;
  final Future<void> Function(ErpAuth updated) onChanged;
  final void Function() onLost;

  ErpAuth _auth;
  Completer<RenewResult>? _inFlight;

  ErpAuth get auth => _auth;

  @override
  String? get accessToken => _auth.accessToken;

  @override
  Future<RenewResult> renew() {
    final running = _inFlight;
    if (running != null) return running.future;
    final completer = Completer<RenewResult>();
    _inFlight = completer;
    () async {
      try {
        final next = await renewer(_auth);
        if (next != null && next.accessToken.isNotEmpty) {
          _auth = next;
          await onChanged(next);
          completer.complete(RenewResult.renewed);
        } else {
          completer.complete(RenewResult.lost);
        }
      } on ApiException catch (e) {
        completer.complete(e.isOffline || e.isServerError ? RenewResult.offline : RenewResult.lost);
      } catch (_) {
        completer.complete(RenewResult.offline);
      } finally {
        _inFlight = null;
      }
    }();
    return completer.future;
  }

  @override
  void onAuthLost() => onLost();

  void replace(ErpAuth auth) => _auth = auth;
}

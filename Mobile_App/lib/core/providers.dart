import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/data/ecosystem_api.dart';
import 'push/push_service.dart';
import 'storage/device_identity.dart';
import 'storage/secure_store.dart';

/// App-wide singletons.  Overridable in tests.
final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());
final deviceIdentityProvider = Provider<DeviceIdentity>((ref) => DeviceIdentity(ref.read(secureStoreProvider)));
final ecosystemApiProvider = Provider<EcosystemApi>((ref) => EcosystemApi());
final pushServiceProvider = Provider<PushService>((ref) => PushService());

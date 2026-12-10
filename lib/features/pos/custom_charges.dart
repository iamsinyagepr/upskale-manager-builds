import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../models/catalogue.dart';

/// A store's enabled custom charges, for the checkout sheet's manual toggles
/// and trigger preview. Mirrors [serviceChargeProvider]'s shape.
final customChargesProvider = FutureProvider.family<List<CustomCharge>, String>(
  (ref, storeId) => ref.watch(backendProvider).customCharges(storeId),
);

import '../../models/order.dart';

/// A sale that never happened, for the preview and the test print.
///
/// **Deliberately awkward.** A long item name that has to be truncated, an item
/// with options under it, a discount and a tip. A sample built from one cheap
/// item on one line tells you nothing about the layout you are editing, and
/// every real receipt that broke would break somewhere this one does not go.
///
/// Shared by the customiser's preview and the printer's test print so the two
/// agree: a test print that used different data would answer a question nobody
/// asked.
final sampleReceiptOrder = Order.fromJson({
  'id': 'sample',
  'order_number': 'A-1042',
  'store_id': 'sample',
  'customer_name': 'Walk-in',
  'status': 'delivered',
  'payment_status': 'paid',
  'payment_method': 'cash',
  'fulfilment_type': 'pickup',
  'channel': 'pos',
  'currency': 'ZAR',
  'subtotal_cents': 21500,
  'delivery_fee_cents': 0,
  'discount_cents': 1500,
  'tip_cents': 500,
  'total_cents': 20500,
  'created_at': '2026-09-02T12:30:00Z',
  'items': [
    {
      'id': '1',
      'product_name': 'Wicked Zinger Box Lrg Buddy',
      'quantity': 1,
      'unit_price_cents': 12900,
      'addons_total_cents': 0,
      'line_total_cents': 12900,
      'markup_cents': 0,
      'addons': [
        {'group_name': 'Side', 'name': 'Chips', 'quantity': 1},
        {'group_name': 'Drink', 'name': 'Coke 440ml', 'quantity': 1},
      ],
    },
    {
      'id': '2',
      'product_name': 'Coleslaw',
      'quantity': 2,
      'unit_price_cents': 4300,
      'addons_total_cents': 0,
      'line_total_cents': 8600,
      'markup_cents': 0,
      'addons': <Map<String, dynamic>>[],
    },
  ],
});

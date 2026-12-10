import 'package:flutter/material.dart';

import '../../models/roles.dart';

/// A top-level place in the app.
///
/// The reference app's `DashWrapper` hardcodes three buttons — Sell, Cashback,
/// Flash — with Orders and Admin commented out beside them. Upskale Manager cannot:
/// what a credential opens is decided by `GET /me/roles`, so the rail is built
/// from what came back rather than from a list in the layout.
///
/// Each carries an icon and a short label: the rail draws the icon with the
/// label under it, as the console's pill navigation does, so the shapes are
/// learned by muscle memory without anyone having to guess at them first.
enum ShellDestination {
  orders('Orders', Icons.receipt_long),
  sell('Sell', Icons.point_of_sale),
  menu('Menu', Icons.restaurant_menu),
  cashback('Cashback', Icons.account_balance_wallet),
  flash('Flash', Icons.bolt),
  jobs('Jobs', Icons.delivery_dining),
  shops('Shops', Icons.storefront),
  kitchen('Kitchen', Icons.soup_kitchen),
  admin('Admin', Icons.tune),
  stock('Stock', Icons.inventory_2),

  /// Open tills (and the hanging ones) and every handover - see TillsScreen.
  tills('Tills', Icons.history),
  staff('Staff', Icons.groups),
  franchises('Franchises', Icons.corporate_fare),

  /// The web console, inside the app - see ConsoleScreen.
  console('Tillset', Icons.open_in_browser),
  account('Account', Icons.person);

  const ShellDestination(this.label, this.icon);

  /// Shown under the rail's icon, and what a screen reader announces.
  final String label;

  final IconData icon;
}

/// Which destinations this credential opens.
///
/// Order matters — it is the order of the rail, and the first entry is where
/// the app lands. Staff land on the queue rather than on the till: a manager
/// app that opens on a cash register buries the thing most people opened it for.
List<ShellDestination> destinationsFor(Roles roles) {
  final out = <ShellDestination>[];

  if (roles.isStaff) {
    // Cashback and Flash are NOT here: they moved onto the till's own header,
    // because both are things done mid-sale with a customer at the counter
    // rather than places somebody navigates to. See PosScreen.
    out.addAll(const [
      ShellDestination.orders,
      ShellDestination.sell,
      ShellDestination.menu,
    ]);
  } else if (roles.isCoordinator) {
    // The queue and nothing else. A coordinator is not at a counter, so the
    // till, the cash-up and the card machine are not theirs - and this is the
    // branch that makes that true rather than the mode filter, which can only
    // narrow what is offered here.
    out.add(ShellDestination.orders);
    // **Availability, not the menu.** Stopping orders and marking things sold
    // out are the two things a coordinator gets phoned about, and both are
    // already theirs on the server - requireStoreAccess passes any staff row.
    // What stays out of reach is prices and the menu itself, which is
    // requireStoreOwner's line and not one this rail can move.
    out.add(ShellDestination.shops);
  }

  // **Not an `else`.** Somebody can cook at one shop and staff the till at
  // another, and the two are different rooms on different days. The staff
  // branch above is exclusive with coordinating because those are two ways of
  // working the same queue; this is a third job, and it stacks.
  if (roles.isKitchen) out.add(ShellDestination.kitchen);

  if (roles.isDriver) out.add(ShellDestination.jobs);
  if (roles.isAdmin) {
    // **Stock, and the console for everything else.** This app is for the
    // shift: the till, the kitchen, the queue, deliveries and stock. Setting
    // the business up - stores, staff, drivers, franchises, the menu, charges,
    // the numbers - is desk work the web console does, and it opens in here
    // (ConsoleScreen). Admin, Staff and Franchises are no longer on the rail;
    // their screens are unreachable and kept only until they are deleted.
    // Tills too: which are open, which were never cashed up, and the
    // history of every handover - the shift's money, so it's this app's.
    out.addAll(const [
      ShellDestination.stock,
      ShellDestination.tills,
      ShellDestination.console,
    ]);
  }

  out.add(ShellDestination.account);
  return out;
}

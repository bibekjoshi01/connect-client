import 'package:flutter/widgets.dart';

import '../models/call_session.dart';
import '../models/connect_store.dart';

/// Makes the app's store and call session available to every screen.
/// Widgets rebuild on changes by listening with a `ListenableBuilder`.
class ConnectScope extends InheritedWidget {
  const ConnectScope({
    super.key,
    required this.store,
    required this.session,
    this.openContact,
    required super.child,
  });

  final ConnectStore store;
  final CallSession session;

  /// Opens a saved contact, or the add-contact form for an unknown CIDN.
  final void Function(BuildContext context, String cidn)? openContact;

  static ConnectScope _of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ConnectScope>();
    assert(scope != null, 'No ConnectScope above this widget');
    return scope!;
  }

  static ConnectStore storeOf(BuildContext context) => _of(context).store;
  static CallSession sessionOf(BuildContext context) => _of(context).session;
  static void Function(BuildContext, String)? openContactOf(
    BuildContext context,
  ) => _of(context).openContact;

  @override
  bool updateShouldNotify(ConnectScope oldWidget) =>
      !identical(store, oldWidget.store) ||
      !identical(session, oldWidget.session) ||
      openContact != oldWidget.openContact;
}

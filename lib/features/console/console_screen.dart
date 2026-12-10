import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/env.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/states.dart';
import '../auth/password_session.dart';

/// The web console, inside the app: where an owner goes for the numbers and
/// for every edit this app deliberately leaves out — the menu, stores, staff,
/// drivers, franchises, charges, delivery areas, devices and shift history.
///
/// **This app is for the shift.** The till, the kitchen board, the queue,
/// deliveries and stock counts are what a phone or a tablet in a shop is for;
/// building the menu or setting up a store is desk work, and the console
/// already does all of it. Keeping one copy of each editor means one place to
/// get right.
///
/// **Signed in with this device's own sign-in for its shop.** The console's
/// /handoff page (upskaleapp, console/functions/handoff) takes the shop's
/// address and this device's token from the URL's fragment, which is never
/// sent to a server, and keeps the token only if the shop belongs to the
/// Upskale account signed in to the console and the token is an
/// administrator's there. That account sign-in is the one thing the device
/// doesn't hold: the owner signs in to it once, here, and this browser keeps it.
///
/// Only the console's own pages open in here. A link anywhere else (the
/// website, a payment page) goes to the phone's browser, so the shop's token
/// is never in a page this app didn't mean to open.
class ConsoleScreen extends ConsumerStatefulWidget {
  const ConsoleScreen({super.key, this.onClose});

  /// Closes the console: the app's own navigation is hidden while it's open.
  final VoidCallback? onClose;

  @override
  ConsumerState<ConsoleScreen> createState() => _ConsoleScreenState();
}

class _ConsoleScreenState extends ConsumerState<ConsoleScreen> {
  WebViewController? _controller;
  int _progress = 0;
  bool _failed = false;

  /// The console's origin: the only one this browser will show.
  final _console = Uri.parse(Env.consoleUrl);

  bool _isConsole(Uri uri) =>
      uri.scheme == _console.scheme &&
      uri.host == _console.host &&
      uri.port == _console.port;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final session = ref.read(passwordSessionProvider);
    if (session == null || session.isExpired || Env.demoMode) return;
    _controller = _build(ref.read(appConfigProvider).baseUrl, session.token);
  }

  WebViewController _build(String shopUrl, String token) {
    final handoff = _console.replace(
      path: '/handoff',
      fragment:
          'instance=${Uri.encodeComponent(shopUrl)}'
          '&token=${Uri.encodeComponent(token)}',
    );
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (mounted) setState(() => _progress = value);
          },
          onPageStarted: (_) {
            if (mounted && _failed) setState(() => _failed = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() => _failed = true);
            }
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            // Frames inside a console page (a payment form) stay where they are.
            if (!request.isMainFrame || _isConsole(uri)) {
              return NavigationDecision.navigate;
            }
            launchUrl(uri, mode: LaunchMode.externalApplication);
            return NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(handoff);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final controller = _controller;
    if (controller == null) {
      return EmptyState(
        title: Env.demoMode
            ? 'Tillset isn’t available in demo mode'
            : 'Sign in to open Tillset',
        detail:
            'Tillset is where the menu, stores, staff, drivers and the '
            'numbers are managed. It opens here with your sign-in for this shop.',
      );
    }

    return PopScope(
      // Back goes back a page in the console before it leaves it.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await controller.canGoBack()) {
          await controller.goBack();
        } else if (widget.onClose != null) {
          // Back from the console's first page closes it.
          widget.onClose!();
        } else if (context.mounted) {
          Navigator.of(context).maybePop();
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A slim bar: the console has its own navigation and back (the
          // device's back goes back a page in it), so only its name, reload
          // and close.
          Container(
            height: 40,
            padding: const EdgeInsets.fromLTRB(14, 0, 4, 0),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Tillset',
                    style: AppText.bodyStrong.copyWith(
                      color: palette.text,
                      fontSize: 14,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Reload',
                  visualDensity: VisualDensity.compact,
                  iconSize: 20,
                  icon: Icon(Icons.refresh, color: palette.text2),
                  onPressed: controller.reload,
                ),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: 'Close Tillset',
                    visualDensity: VisualDensity.compact,
                    iconSize: 20,
                    icon: Icon(Icons.close, color: palette.text2),
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ),
          if (_progress < 100)
            LinearProgressIndicator(
              value: _progress / 100,
              minHeight: 2,
              color: AppColors.primary,
              backgroundColor: Colors.transparent,
            ),
          Expanded(
            child: _failed
                ? ErrorState(
                    error: 'Couldn’t reach Tillset. Check the connection.',
                    onRetry: () {
                      setState(() => _failed = false);
                      controller.reload();
                    },
                  )
                : WebViewWidget(controller: controller),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:hiddify/features/proxy/deep_search/deep_search_prompt.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class ConnectionWrapper extends StatefulHookConsumerWidget {
  const ConnectionWrapper(this.child, {super.key});

  final Widget child;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ConnectionWrapperState();
}

class _ConnectionWrapperState extends ConsumerState<ConnectionWrapper> {
  @override
  Widget build(BuildContext context) {
    // wowVPN has no settings or user-facing proxy mode; PreviewProxyController drives internal proxy<->tun transitions.
    // a proxy whose search for a way through gave up is offered a deep search
    ref.listen(deepSearchPromptProvider, (_, _) {});

    return widget.child;
  }
}

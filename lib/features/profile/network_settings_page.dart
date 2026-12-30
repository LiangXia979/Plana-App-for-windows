import '../../l10n/l10n.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/nai_proxy.dart';
import '../../core/net/nai_endpoint.dart';
import '../../core/net/network_proxy.dart';
import '../../core/net/proxy_import.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/image_drop.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../core/util/image_pick.dart';
import '../assistant/widgets/desktop_settings_dropdown.dart';

class NetworkSettingsPage extends ConsumerStatefulWidget {
  const NetworkSettingsPage({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  @override
  ConsumerState<NetworkSettingsPage> createState() =>
      _NetworkSettingsPageState();
}

class _NetworkSettingsPageState extends ConsumerState<NetworkSettingsPage> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _address;
  late bool _bypassLocal;
  late ProxySoftware _software;
  late bool _automatic;
  SystemProxy? _preview;
  bool _detecting = false;
  bool _missing = false;
  late bool _expanded = widget.initiallyExpanded;
  bool _toggling = false;
  bool _toggleSaveFailed = false;
  bool _importing = false;
  int _importGeneration = 0;
  String Function(AppLocalizations)? _importMessage;
  bool _saving = false;
  bool _testing = false;
  String Function(AppLocalizations)? _saveMessage;
  String? _testMessage;
  int _probeGeneration = 0;

  @override
  void initState() {
    super.initState();
    final saved = ref.read(networkProxyProvider);
    _address = TextEditingController(text: saved.address);
    _bypassLocal = saved.bypassLocal;
    _software = saved.software;
    _automatic = saved.automatic;
    _preview = saved.system;
    if (_automatic) unawaited(_detect());
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  NetworkProxySettings get _draft => NetworkProxySettings(
    enabled: ref.read(networkProxyProvider).enabled,
    address: _automatic
        ? ref.read(networkProxyProvider).address
        : _address.text,
    automatic: _automatic,
    system: _automatic ? _preview : null,
    bypassLocal: _bypassLocal,
    software: _software,
  );

  void _changed() {
    _missing = false;
    _importGeneration++;
    _importMessage = null;
    _probeGeneration++;
    _testMessage = null;
    _saveMessage = null;
  }

  Future<void> _detect() async {
    if (_detecting) return;
    setState(() {
      _detecting = true;
      _changed();
    });
    final result = await ref
        .read(networkProxyProvider.notifier)
        .refreshSystem();
    if (!mounted) return;
    setState(() {
      _preview = result;
      _detecting = false;
    });
  }

  void _changeMode(bool automatic) {
    setState(() {
      _automatic = automatic;
      _expanded = true;
      _changed();
    });
    if (automatic) unawaited(_detect());
  }

  Future<void> _setEnabled(bool enabled) async {
    if (_toggling || _saving) return;
    setState(() {
      _toggling = true;
      _missing = false;
      _toggleSaveFailed = false;
    });
    try {
      await ref.read(networkProxyProvider.notifier).setEnabled(enabled);
    } on FormatException {
      if (mounted) setState(() => _missing = true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _toggleSaveFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_automatic) {
      await _detect();
      if (!mounted || _preview == null) return;
    }
    final next = _draft;
    setState(() {
      _saving = true;
      _saveMessage = null;
    });
    try {
      await ref
          .read(networkProxyProvider.notifier)
          .saveConfiguration(
            address: next.address,
            automatic: next.automatic,
            system: next.system,
            bypassLocal: next.bypassLocal,
            software: next.software,
          );
      if (next.effectiveAddress case final address?) {
        ref.invalidate(detectedProxySoftwareProvider(address));
      }
      if (!mounted) return;
      setState(() {
        if (!_automatic) _address.text = ref.read(networkProxyProvider).address;
        _toggleSaveFailed = false;
        _saveMessage = (l) => l.proxyOptionsSaved;
      });
      _form.currentState!.validate();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saveMessage = (l) => l.proxyOptionsUnsaved;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<List<ProxyAddressCandidate>> _recognize(Uint8List bytes) async =>
      parseProxyAddresses(await ref.read(proxyImageRecognizerProvider)(bytes));

  Future<void> _import(
    Future<List<ProxyAddressCandidate>?> Function() read,
  ) async {
    if (_automatic || _importing || _saving) return;
    final generation = ++_importGeneration;
    setState(() {
      _expanded = true;
      _importing = true;
      _importMessage = null;
    });
    try {
      final candidates = await read();
      if (!mounted || generation != _importGeneration || candidates == null) {
        return;
      }
      if (candidates.isEmpty) {
        setState(() => _importMessage = (l) => l.proxyAddressNotFound);
        return;
      }
      final selected = candidates.length == 1
          ? candidates.single
          : await showDialog<ProxyAddressCandidate>(
              context: context,
              builder: (context) => SimpleDialog(
                title: Text(context.l10n.desktopChooseADetectedProxyAddress),
                children: [
                  for (final candidate in candidates)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, candidate),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(candidate.address),
                            Text(
                              candidate.source,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.l10n.cancel),
                  ),
                ],
              ),
            );
      if (!mounted || generation != _importGeneration || selected == null) {
        return;
      }
      setState(() {
        _address.text = selected.address;
        _software = ProxySoftware.auto;
        _changed();
        _importMessage = (l) => l.proxyAddressFilled(selected.address);
      });
      _form.currentState?.validate();
    } on FormatException catch (e) {
      if (mounted && generation == _importGeneration) {
        setState(() => _importMessage = (_) => e.message);
      }
    } catch (_) {
      if (mounted && generation == _importGeneration) {
        setState(() => _importMessage = (l) => l.proxyReadAgain);
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _paste() => _import(() async {
    final content = await ref.read(proxyClipboardReaderProvider)();
    if (content.hasImage) return _recognize(await proxyClipboardImage(content));
    if (content.hasText) return parseProxyAddresses(content.text!);
    throw FormatException(l10nNow.proxyClipboardEmpty);
  });

  Future<void> _pickScreenshot() => _import(() async {
    final picked = await pickImageFile(context);
    return picked == null ? null : _recognize(picked.bytes);
  });

  void _showProxyHelp() {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        final l = ctx.l10n;
        final topics = [
          (
            l.desktopLocalProxy,
            [
              l.desktopConnectThroughClashOrAnotherProxyAppStart,
              l.desktop7890IsAnExampleUseYourProxyApp,
            ],
          ),
          (
            l.proxySaveApply,
            [
              if (Platform.isWindows) l.proxyAutoApplyHint,
              l.desktopSaveAndApplyUpdatesTheAddressAppName,
              l.desktopTestTheEnteredProxyWithNovelAITestingDoes,
            ],
          ),
          (
            l.desktopActiveConnectionPath,
            [
              l.desktopTheLocalProxyAppliesToPlanaNetworkRequests,
              l.desktopThePathAboveIsForOfficialNovelAIRequests,
              l.desktopBypassLocalhostLocalNamesAndPrivateIPAddresses,
            ],
          ),
        ];
        return AlertDialog(
          title: Text(l.proxyGuide),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, (heading, lines)) in topics.indexed) ...[
                  if (index > 0) const SizedBox(height: 16),
                  Text(
                    heading,
                    style: ctx.texts.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(line),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.close),
            ),
          ],
        );
      },
    );
  }

  Future<void> _test() async {
    if (!_form.currentState!.validate()) return;
    if (_automatic) {
      await _detect();
      if (!mounted || _preview == null) return;
    }
    final generation = ++_probeGeneration;
    final draft = _draft;
    setState(() {
      _testing = true;
      _testMessage = null;
    });
    String result;
    try {
      result = await ref.read(networkProxyProbeProvider)(draft);
    } catch (_) {
      result = l10nNow.proxyTestIncomplete;
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (generation == _probeGeneration) _testMessage = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Desktop settings retain nested pages. Follow changes from another entry
    // only while this form is untouched; never replace an unsaved draft.
    ref.listen(networkProxyProvider, (previous, next) {
      if (next.automatic && next.system != previous?.system && _automatic) {
        setState(() {
          _preview = next.system;
          _changed();
        });
      }
      if (!_saving &&
          previous != null &&
          previous.automatic == _automatic &&
          (previous.automatic != next.automatic ||
              previous.address != next.address ||
              previous.bypassLocal != next.bypassLocal ||
              previous.software != next.software) &&
          _address.text == previous.address &&
          _bypassLocal == previous.bypassLocal &&
          _software == previous.software) {
        setState(() {
          _address.text = next.address;
          _bypassLocal = next.bypassLocal;
          _software = next.software;
          _automatic = next.automatic;
          _preview = next.system;
          _changed();
        });
      }
    });
    final saved = ref.watch(networkProxyProvider);
    final relay = ref.watch(naiProxyProvider);
    final active = saved.effectiveAddress;
    final missing = _automatic && _preview == null;
    final busy = _saving || _detecting || _toggling || _importing;
    final detected =
        saved.enabled && active != null && saved.software == ProxySoftware.auto
        ? ref.watch(detectedProxySoftwareProvider(active)).value ??
              ProxySoftware.auto
        : saved.software;
    final environmentProxy =
        !saved.enabled &&
        HttpClient.findProxyFromEnvironment(
              Uri.parse(relay ? kNaiProxyBase : kNaiOfficialBase),
            ) !=
            'DIRECT';
    final dirty =
        saved.automatic != _automatic ||
        (!_automatic && saved.address != _address.text) ||
        saved.bypassLocal != _bypassLocal ||
        saved.software != _software;
    final small = context.texts.bodySmall!.copyWith(
      color: context.scheme.onSurfaceVariant,
    );
    return SettingsScaffold(
      appBar: AppBar(title: Text(context.l10n.desktopNetworkAndProxy)),
      body: ImageDropRegion(
        label: context.l10n.desktopReadProxySettingsFromAScreenshot,
        acceptInternal: false,
        pasteDefault: true,
        // Keep claiming repeated pastes during OCR, so they cannot fall through
        // to the workspace's generic artwork importer.
        onDrop: (images, _) async {
          unawaited(_import(() => _recognize(images.single.bytes)));
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
          children: [
            const SettingsPageHeader(),
            _NetworkCard(
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      button: true,
                      expanded: _expanded,
                      child: InkWell(
                        key: const ValueKey('network-proxy-expand'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() => _expanded = !_expanded),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  context.l10n.desktopLocalProxy,
                                  style: context.texts.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: context.l10n.proxyGuide,
                                icon: const Icon(Icons.info_outline, size: 19),
                                onPressed: _showProxyHelp,
                              ),
                              Tooltip(
                                message: _expanded
                                    ? context.l10n.proxyCollapseDetails
                                    : context.l10n.proxyExpandDetails,
                                preferBelow: false,
                                excludeFromSemantics: true,
                                child: SizedBox.square(
                                  dimension: 40,
                                  child: Icon(
                                    _expanded
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                    color: context.scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.l10n.desktopUseLocalHTTPProxy),
                      subtitle: Text(
                        context
                            .l10n
                            .desktopTakesEffectImmediatelyUsingTheSavedAddress,
                      ),
                      value: saved.enabled,
                      onChanged: _saving || _toggling || _detecting
                          ? null
                          : _setEnabled,
                    ),
                    if (_missing && !missing)
                      Text(context.l10n.proxySystemMissing, style: small),
                    if (_toggleSaveFailed) ...[
                      Text(context.l10n.proxyToggleUnsaved, style: small),
                      TextButton(
                        onPressed: _saving || _toggling
                            ? null
                            : () => _setEnabled(
                                ref.read(networkProxyProvider).enabled,
                              ),
                        child: Text(context.l10n.desktopRetrySavingProxyToggle),
                      ),
                    ],
                    if (Platform.isWindows) ...[
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            context.l10n.proxyAddressMode,
                            style: context.texts.bodyMedium,
                          ),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: false,
                                label: Text(context.l10n.studioManual),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text(context.l10n.proxyAutoSystem),
                              ),
                            ],
                            selected: {_automatic},
                            onSelectionChanged: busy
                                ? null
                                : (values) => _changeMode(values.single),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_automatic) ...[
                      Wrap(
                        spacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (_detecting)
                            Text(context.l10n.detecting)
                          else if (_preview case final proxy?)
                            SelectableText(
                              proxy.http == proxy.https
                                  ? proxy.https
                                  : 'HTTP  ${proxy.http}\nHTTPS  ${proxy.https}',
                            ),
                          TextButton.icon(
                            key: const ValueKey('proxy-system-refresh'),
                            onPressed: busy ? null : _detect,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: Text(context.l10n.desktopDetectAgain),
                          ),
                        ],
                      ),
                      Text(
                        missing && !_detecting
                            ? context.l10n.proxySystemMissing
                            : context.l10n.proxySystemHint,
                        style: missing && !_detecting
                            ? small.copyWith(color: context.scheme.error)
                            : small,
                      ),
                    ] else ...[
                      TextFormField(
                        key: const ValueKey('network-proxy-address'),
                        controller: _address,
                        enabled: !_saving,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText:
                              context.l10n.desktopHTTPOrMixedProxyAddress,
                          hintText: kDefaultNetworkProxyAddress,
                          border: OutlineInputBorder(),
                          errorMaxLines: 3,
                        ),
                        validator: (value) {
                          try {
                            NetworkProxySettings.normalizeAddress(value ?? '');
                            return null;
                          } on FormatException catch (e) {
                            return e.message;
                          }
                        },
                        onChanged: (_) => setState(() {
                          _expanded = true;
                          _changed();
                        }),
                      ),
                    ],
                    if (!_expanded && dirty)
                      TextButton(
                        onPressed: () => setState(() => _expanded = true),
                        child: Text(
                          context.l10n.desktopUnsavedChangesExpandToSave,
                        ),
                      ),
                    if (_expanded) ...[
                      if (!_automatic) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _saving || _importing ? null : _paste,
                              icon: const Icon(Icons.content_paste, size: 18),
                              label: Text(
                                _importing
                                    ? context.l10n.detecting
                                    : context.l10n.proxyPasteLabel,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: _saving || _importing
                                  ? null
                                  : _pickScreenshot,
                              icon: const Icon(Icons.image_search, size: 18),
                              label: Text(context.l10n.desktopSelectScreenshot),
                            ),
                            Text(
                              context
                                  .l10n
                                  .desktopCopyAScreenshotOrAddressThenChoosePaste,
                              style: small,
                            ),
                          ],
                        ),
                        if (_importMessage != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(_importMessage!(context.l10n)),
                          ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            context.l10n.desktopAppNameForTheConnectionPath,
                            style: context.texts.bodyMedium,
                          ),
                          SizedBox(
                            width: 320,
                            child: DesktopSettingsDropdown<ProxySoftware>(
                              id: 'network-proxy-software',
                              label: context
                                  .l10n
                                  .desktopAppNameForTheConnectionPath,
                              value: _software,
                              options: ProxySoftware.values,
                              labelOf: (value) => value == ProxySoftware.auto
                                  ? context.l10n.autoDetect
                                  : proxySoftwareLabel(
                                      value,
                                      labels: context.l10n,
                                    ),
                              enabled: !_saving,
                              onChanged: (value) => setState(() {
                                _software = value;
                                _changed();
                              }),
                            ),
                          ),
                        ],
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          context
                              .l10n
                              .desktopConnectDirectlyToLocalNetworkAddresses,
                        ),
                        value: _bypassLocal,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() {
                                _bypassLocal = v!;
                                _changed();
                              }),
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: busy || missing ? null : _save,
                            icon: const Icon(Icons.check, size: 18),
                            label: Text(
                              _saving
                                  ? context.l10n.savingEllipsis
                                  : context.l10n.proxySaveApply,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy || missing || _testing
                                ? null
                                : _test,
                            icon: const Icon(Icons.network_check, size: 18),
                            label: Text(
                              _testing
                                  ? context.l10n.proxyTestBusy
                                  : context.l10n.proxyTestButton,
                            ),
                          ),
                          if (dirty)
                            Text(
                              context.l10n.desktopUnappliedChanges,
                              style: small,
                            ),
                        ],
                      ),
                      if (_saveMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(_saveMessage!(context.l10n)),
                        ),
                      if (_testMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(_testMessage!),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            const NaiRelayCard(),
            const SizedBox(height: 12),
            _NetworkCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.desktopActiveConnectionPath,
                    style: context.texts.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    saved.enabled && active == null
                        ? context.l10n.proxySystemMissing
                        : appliedProxyRoute(
                            saved,
                            labels: context.l10n,
                            relay: relay,
                            detected: detected,
                            environmentProxy: environmentProxy,
                          ),
                  ),
                  if (saved.enabled && active != null) ...[
                    const SizedBox(height: 8),
                    Text(context.l10n.localProxyAddress(active), style: small),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          saved.software != ProxySoftware.auto
                              ? context.l10n.proxyNameManual
                              : detected == ProxySoftware.auto
                              ? context.l10n.proxyNameGeneric
                              : context.l10n.proxyNameDetected(
                                  proxySoftwareLabel(
                                    detected,
                                    labels: context.l10n,
                                  ),
                                ),
                          style: small,
                        ),
                        if (saved.software == ProxySoftware.auto)
                          TextButton(
                            onPressed: () => ref.invalidate(
                              detectedProxySoftwareProvider(active),
                            ),
                            child: Text(context.l10n.desktopDetectAgain),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NaiRelayCard extends ConsumerWidget {
  const NaiRelayCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _NetworkCard(
    child: SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        context.l10n.relayUiTitle,
        style: context.texts.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      ),
      subtitle: Text(context.l10n.relayUiHint),
      value: ref.watch(naiProxyProvider),
      onChanged: (value) => ref.read(naiProxyProvider.notifier).set(value),
    ),
  );
}

class _NetworkCard extends StatelessWidget {
  const _NetworkCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: context.scheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(16),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );
}

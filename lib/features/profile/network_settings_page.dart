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
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  NetworkProxySettings get _draft => NetworkProxySettings(
    enabled: ref.read(networkProxyProvider).enabled,
    address: _address.text,
    bypassLocal: _bypassLocal,
    software: _software,
  );

  void _changed() {
    _importGeneration++;
    _importMessage = null;
    _probeGeneration++;
    _testMessage = null;
    _saveMessage = null;
  }

  Future<void> _setEnabled(bool enabled) async {
    if (_toggling || _saving) return;
    setState(() {
      _toggling = true;
      _toggleSaveFailed = false;
    });
    try {
      await ref.read(networkProxyProvider.notifier).setEnabled(enabled);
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
            bypassLocal: next.bypassLocal,
            software: next.software,
          );
      ref.invalidate(detectedProxySoftwareProvider(next.address));
      if (!mounted) return;
      setState(() {
        _address.text = ref.read(networkProxyProvider).address;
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
    if (_importing || _saving) return;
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

  Future<void> _test() async {
    if (!_form.currentState!.validate()) return;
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
      if (!_saving &&
          previous != null &&
          (previous.address != next.address ||
              previous.bypassLocal != next.bypassLocal ||
              previous.software != next.software) &&
          _address.text == previous.address &&
          _bypassLocal == previous.bypassLocal &&
          _software == previous.software) {
        setState(() {
          _address.text = next.address;
          _bypassLocal = next.bypassLocal;
          _software = next.software;
          _changed();
        });
      }
    });
    final saved = ref.watch(networkProxyProvider);
    final relay = ref.watch(naiProxyProvider);
    final detected = saved.enabled && saved.software == ProxySoftware.auto
        ? ref.watch(detectedProxySoftwareProvider(saved.address)).value ??
              ProxySoftware.auto
        : saved.software;
    final environmentProxy =
        !saved.enabled &&
        HttpClient.findProxyFromEnvironment(
              Uri.parse(relay ? kNaiProxyBase : kNaiOfficialBase),
            ) !=
            'DIRECT';
    final dirty =
        saved.address != _address.text ||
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
                          padding: const EdgeInsets.only(left: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  context.l10n.desktopLocalProxy,
                                  style: context.texts.titleMedium,
                                ),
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
                    const SizedBox(height: 6),
                    Text(
                      context
                          .l10n
                          .desktopConnectThroughClashOrAnotherProxyAppStart,
                      style: small,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.l10n.desktopUseLocalHTTPProxy),
                      subtitle: Text(
                        context
                            .l10n
                            .desktopTakesEffectImmediatelyUsingTheSavedAddress,
                      ),
                      value: saved.enabled,
                      onChanged: _saving || _toggling ? null : _setEnabled,
                    ),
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
                    TextFormField(
                      key: const ValueKey('network-proxy-address'),
                      controller: _address,
                      enabled: !_saving,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: context.l10n.desktopHTTPOrMixedProxyAddress,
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
                    const SizedBox(height: 8),
                    Text(
                      context.l10n.desktop7890IsAnExampleUseYourProxyApp,
                      style: small,
                    ),
                    if (!_expanded && dirty)
                      TextButton(
                        onPressed: () => setState(() => _expanded = true),
                        child: Text(
                          context.l10n.desktopUnsavedChangesExpandToSave,
                        ),
                      ),
                    if (_expanded) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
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
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context
                            .l10n
                            .desktopCopyAScreenshotOrAddressThenChoosePaste,
                        style: small,
                      ),
                      if (_importMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(_importMessage!(context.l10n)),
                        ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<ProxySoftware>(
                        key: ValueKey('proxy-software-${_software.name}'),
                        initialValue: _software,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText:
                              context.l10n.desktopAppNameForTheConnectionPath,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: ProxySoftware.auto,
                            child: Text(context.l10n.autoDetect),
                          ),
                          DropdownMenuItem(
                            value: ProxySoftware.clash,
                            child: Text('Clash'),
                          ),
                          DropdownMenuItem(
                            value: ProxySoftware.other,
                            child: Text(context.l10n.desktopProxyApplication),
                          ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() {
                                _software = value!;
                                _changed();
                              }),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          context
                              .l10n
                              .desktopConnectDirectlyToLocalNetworkAddresses,
                        ),
                        subtitle: Text(
                          context
                              .l10n
                              .desktopBypassLocalhostLocalNamesAndPrivateIPAddresses,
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
                            onPressed: _saving || _importing || _toggling
                                ? null
                                : _save,
                            icon: const Icon(Icons.check, size: 18),
                            label: Text(
                              _saving
                                  ? context.l10n.savingEllipsis
                                  : context.l10n.proxySaveApply,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _saving || _testing || _importing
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
                      const SizedBox(height: 10),
                      Text(
                        context
                            .l10n
                            .desktopSaveAndApplyUpdatesTheAddressAppName,
                        style: small,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context
                            .l10n
                            .desktopTestTheEnteredProxyWithNovelAITestingDoes,
                        style: small,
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
                    style: context.texts.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    appliedProxyRoute(
                      saved,
                      labels: context.l10n,
                      relay: relay,
                      detected: detected,
                      environmentProxy: environmentProxy,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    saved.enabled
                        ? context.l10n.localProxyAddress(saved.address)
                        : relay
                        ? context.l10n.relayActiveUi
                        : environmentProxy
                        ? context.l10n.systemProxyUi
                        : context.l10n.directActiveUi,
                    style: small,
                  ),
                  if (saved.enabled)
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
                              detectedProxySoftwareProvider(saved.address),
                            ),
                            child: Text(context.l10n.desktopDetectAgain),
                          ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Text(
                    context
                        .l10n
                        .desktopTheLocalProxyAppliesToPlanaNetworkRequests,
                    style: small,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context
                        .l10n
                        .desktopThePathAboveIsForOfficialNovelAIRequests,
                    style: small,
                  ),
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
      title: Text(context.l10n.relayUiTitle, style: context.texts.titleSmall),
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

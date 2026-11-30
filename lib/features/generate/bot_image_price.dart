import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_mode.dart';
import '../../core/net/anlas_provider.dart';
import '../../l10n/l10n.dart';
import 'models.dart';

enum _QuoteStatus { loading, unavailable, relayUnavailable, relayDisabled }

/// Bot image quotes use yuan per image. Direct keys and shared-pool Anlas
/// estimates keep their own calculation and billing units.
class BotImagePrice {
  const BotImagePrice(this.yuan) : _status = null;
  const BotImagePrice._unavailable(this._status) : yuan = null;
  final double? yuan;
  final _QuoteStatus? _status;

  bool get free => yuan == 0;
  String? statusLabel(AppLocalizations l) => switch (_status) {
    _QuoteStatus.loading => l.promptTokenPriceQuery,
    _QuoteStatus.unavailable => l.noQuote,
    _QuoteStatus.relayUnavailable => l.relayUnavailableUi,
    _QuoteStatus.relayDisabled => l.relayDisabledUi,
    null => null,
  };

  String label(AppLocalizations l) =>
      statusLabel(l) ??
      (free ? l.free : l.perImagePrice(formatRelayPrice(yuan!, l)));

  String forCount(int n, AppLocalizations l) => yuan == null || free || n <= 1
      ? label(l)
      : l.totalImagePrice(label(l), formatRelayPrice(yuan! * n, l));
}

String formatRelayPrice(double price, AppLocalizations l) {
  if (price == 0) return l.free;
  // The service also quotes fractions of a fen.
  final fen = price * 100;
  final digits = (fen - fen.round()).abs() > 1e-8 ? 3 : 2;
  return '¥${price.toStringAsFixed(digits)}';
}

final botImagePriceProvider = Provider.autoDispose
    .family<BotImagePrice?, String>((ref, model) {
      if (!model.startsWith('NAI ') ||
          ref.watch(authModeProvider).value != AuthMode.bot) {
        return null;
      }
      final response = ref.watch(naiQuotaProvider);
      final quota = response.asData?.value;
      if (quota == null) {
        return BotImagePrice._unavailable(
          response.isLoading ? _QuoteStatus.loading : _QuoteStatus.unavailable,
        );
      }
      if (!quota.relayOnly) return null;
      if (!quota.relayAvailable) {
        return const BotImagePrice._unavailable(_QuoteStatus.relayUnavailable);
      }
      if (!quota.relayEnabled) {
        return const BotImagePrice._unavailable(_QuoteStatus.relayDisabled);
      }
      final price = isNai5Model(model)
          ? quota.relayPrice
          : model.startsWith('NAI 4.5')
          ? quota.relayPrice45
          : quota.relayPriceLegacy;
      return BotImagePrice(price);
    });

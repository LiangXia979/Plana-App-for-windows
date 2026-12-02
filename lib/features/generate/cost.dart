import 'dart:math';

import '../gallery/upscale_model.dart' show enhanceMaxTargetSize;
import 'models.dart';

/// V5 涨价系数。官方前端:base 算完后 `if (family === v5) M *= 1.5`。
///
/// 只作用于 base(大图/高步的那部分),**不作用于**角色参考的 5 点/张、也不作用
/// 于 Vibe 附加费。免费尺寸本就 0 点,乘几倍还是 0 —— 所以「涨价」只有超尺寸/
/// 超步数的图才感受得到。
const _v5Multiplier = 1.5;

/// 单张 base 点数(不含 Vibe / 角色参考附加费,也不含免费档判定与图生图折算)。
///
/// 逐字对齐官方前端 bundle(V5 上线后重扒,2026-08-23,与 web `costCalculator.ts`
/// 及后端 `calculate_anlas_cost` 同源):
///
///     M = ceil(A·px + B·px·steps)     // 无 SMEA(V4 起已废弃,本项目全程不发),系数恒 1
///     if V5: M *= 1.5
///     max(ceil(M), 2)
///
/// 原来写成 `5.773e-7·px·(steps+5)` 是等价近似(差 <0.4%),但两式在边界上会各自
/// 取整到不同的整数;既然官方原值扒到了就用原值,免得按钮上的预估和账单里记的账
/// 差 1 点 —— 那种差额没法解释,只会让人怀疑两边都不准。
///
/// ⚠ ×1.5 之后必须**再 ceil 一次**:括号里那步已经取整成整数,×1.5 会产生 .5。
int _baseCost(int pixels, int steps, {required bool isV5}) {
  var cost =
      (2.951823174884865e-6 * pixels + 5.753298233447344e-7 * pixels * steps)
          .ceilToDouble();
  if (isV5) cost *= _v5Multiplier;
  return max(2, cost.ceil());
}

/// V5 的免费尺寸是否**已经不免费**了。
///
/// V5 免费尺寸图吃的是 Opus 充电式额度([NaiUsage]),额度见底后 NAI **不报错**,
/// 而是安静地改按 Anlas 计价 —— 那会儿还显示「免费」,用户就是在不知情的状态下
/// 花钱。见 `v5ChargedProvider`(只对 token 直连线成立)。
bool _v5NoLongerFree(String model, bool v5Charged) =>
    v5Charged && isNai5Model(model);

/// Max 图生图放大由服务端决定目标尺寸，其余生成按实际提交尺寸计费。
({int w, int h}) billedGenerationSize(GenerateState s) =>
    s.img2img?.upscaledEnhance == true && s.inpaint == null
    ? enhanceMaxTargetSize(s.params.width, s.params.height)
    : (w: s.params.width, h: s.params.height);

/// 单张生成成本预估(对齐 web costCalculator):Opus 且 steps≤28 且
/// 像素≤1048576 免费;否则走 [_baseCost](NAI 5 两档在那里 ×1.5),最低 2。
/// 图生图按强度折算;Vibe 第 5 张起每张 +2、角色参考每张 +5(两者免费档也照收;
/// 参考图按当前模型和生成方式计费)。
///
/// [v5Charged] = V5 额度已见底,免费尺寸转按 Anlas 计价,见 [_v5NoLongerFree]。
int estimateCost(
  GenerateState s, {
  required bool isOpus,
  bool v5Charged = false,
}) {
  final size = billedGenerationSize(s);
  final img = s.img2img;
  return _estimate(
    s,
    pixels: size.w * size.h,
    strength:
        s.inpaint?.strength ?? (img?.image != null ? img!.strength : null),
    inpaint: s.inpaint != null,
    isOpus: isOpus,
    v5Charged: v5Charged,
  );
}

/// 预览指定发送尺寸的重绘或图生图放大。两者对精确参考的支持由模型决定。
int estimateInpaintCost(
  GenerateState s, {
  required bool isOpus,
  required int sendW,
  required int sendH,
  required double strength,
  bool v5Charged = false,
  bool inpaint = true,
}) => _estimate(
  s,
  pixels: sendW * sendH,
  strength: strength,
  inpaint: inpaint,
  isOpus: isOpus,
  v5Charged: v5Charged,
);

int _estimate(
  GenerateState s, {
  required int pixels,
  required double? strength,
  required bool inpaint,
  required bool isOpus,
  required bool v5Charged,
}) {
  final p = s.params;
  if (isModalModel(p.model)) return 0;
  final free =
      isOpus &&
      p.activeSteps <= 28 &&
      pixels <= 1048576 &&
      !_v5NoLongerFree(p.model, v5Charged);
  var base = _baseCost(pixels, p.activeSteps, isV5: isNai5Model(p.model));
  if (strength != null) base = max(2, (base * strength).ceil());
  final vibeExtra = vibeSupportsModel(p.model)
      ? max(0, s.enabledVibes - 4) * 2
      : 0;
  final refExtra = s.usableCharRefs(inpaint: inpaint).length * 5;
  return (free ? 0 : base) + vibeExtra + refExtra;
}

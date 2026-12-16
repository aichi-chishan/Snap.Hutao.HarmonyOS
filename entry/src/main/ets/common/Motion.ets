/**
 * Motion.ets
 * 全局动效令牌与构建器（对齐鸿蒙官方动效规范：弹簧曲线驱动、非对称转场、错峰进场）：
 *   - springs：统一弹性曲线（响应快、回弹自然，达终点速度归零不"戛然而止"）
 *   - pageSwitch()：内嵌页面切换的非对称转场（进场轻微上浮并渐显，出场只渐隐）
 *   - staggerDelay()：列表/卡片错峰进场的逐项延迟
 *   - riseIn()：卡片进场转场（配合 transition 用）
 */
import { curves } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';

export class Motion {
  /** 应用内偏好，由启动恢复与设置页发布；不是系统辅助功能状态。 */
  static isReducedMotion(): boolean {
    return AppStorage.get<boolean>('reduceMotion') === true;
  }

  static setReducedMotion(enabled: boolean): void {
    AppStorage.setOrCreate<boolean>('reduceMotion', enabled);
  }

  /** API 26 沉浸光感可用性（compatibleSdkVersion 已升 26，此门控仅作防御性回退） */
  static detectImmersive(): boolean {
    try {
      return deviceInfo.apiAvailable('26.0.0');
    } catch (e) {
      return false;
    }
  }

  /** 常规弹性（卡片按压/选择态切换） */
  static spring(): curves.ICurve {
    if (Motion.isReducedMotion()) {
      // API 9：单步起点跳变，不保留位移/缩放过程或弹簧过冲。
      return curves.stepsCurve(1, false);
    }
    return curves.springMotion(0.34, 0.86);
  }

  /** 稍快弹性（小元素） */
  static springFast(): curves.ICurve {
    if (Motion.isReducedMotion()) {
      return curves.stepsCurve(1, false);
    }
    return curves.springMotion(0.28, 0.9);
  }

  /** 柔和弹性（大面板/页面级） */
  static springSoft(): curves.ICurve {
    if (Motion.isReducedMotion()) {
      return curves.stepsCurve(1, false);
    }
    return curves.springMotion(0.42, 0.82);
  }

  /** 标准缓出（非弹性的确定动画，如蒙层渐变） */
  static easeOut(duration: number): AnimateParam {
    return { duration: Motion.isReducedMotion() ? 0 : duration, curve: Curve.Friction };
  }

  /**
   * 保持正文、表格和图标的原始比例。导航指示条的弹簧不延长内容转场。
   */
  static pageSwitch(reduceMotion: boolean = Motion.isReducedMotion()): TransitionEffect {
    if (reduceMotion || Motion.isReducedMotion()) {
      return TransitionEffect.IDENTITY.animation({ duration: 0 });
    }
    return TransitionEffect.asymmetric(
      TransitionEffect.translate({ y: 6 })
        .combine(TransitionEffect.OPACITY)
        .animation(Motion.easeOut(180)),
      TransitionEffect.OPACITY.animation({ duration: 100, curve: Curve.Sharp })
    );
  }

  /**
   * 卡片/条目进场：上浮 + 渐显（spring）。配合 staggerDelay(index) 使用。
   * repeat 标记 false 时首次进场后不再触发（if 挂载驱动）。
   */
  static riseIn(offsetVp: number = 18): TransitionEffect {
    if (Motion.isReducedMotion()) {
      return TransitionEffect.IDENTITY.animation({ duration: 0 });
    }
    return TransitionEffect.asymmetric(
      TransitionEffect.translate({ y: offsetVp })
        .combine(TransitionEffect.OPACITY)
        .animation({ curve: Motion.springSoft() }),
      TransitionEffect.IDENTITY.animation({ duration: 0 })
    );
  }

  /** Animate the whole modal once. Incoming pages replace the icon grid independently. */
  static wishCover(reduced: boolean): TransitionEffect {
    if (reduced || Motion.isReducedMotion()) { return TransitionEffect.IDENTITY.animation({ duration: 0 }); }
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.975, y: 0.975 }))
        .animation(Motion.easeOut(185)),
      TransitionEffect.OPACITY.animation(Motion.easeOut(115))
    );
  }

  static batchItem(reduced: boolean): TransitionEffect {
    if (reduced || Motion.isReducedMotion()) { return TransitionEffect.IDENTITY.animation({ duration: 0 }); }
    return TransitionEffect.asymmetric(
      TransitionEffect.translate({ y: 5 }).combine(TransitionEffect.OPACITY).animation(Motion.easeOut(150)),
      TransitionEffect.OPACITY.animation(Motion.easeOut(75))
    );
  }

  /** 错峰进场延迟（ms）：index 从 0 起，步进 40ms，封顶 320ms */
  static staggerDelay(index: number, stepMs: number = 40, capMs: number = 320): number {
    if (Motion.isReducedMotion()) {
      return 0;
    }
    return Math.min(capMs, Math.max(0, index) * stepMs);
  }
}

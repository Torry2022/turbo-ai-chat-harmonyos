export const DIALOG_MOTION_DURATION: number = 160

export function dialogFade(): TransitionEffect {
  return TransitionEffect.OPACITY.animation({ duration: DIALOG_MOTION_DURATION, curve: Curve.EaseOut })
}

export function dialogScale(): TransitionEffect {
  return TransitionEffect.scale({ x: 0.98, y: 0.98 })
    .animation({ duration: DIALOG_MOTION_DURATION, curve: Curve.EaseOut })
}

export function compactDialogWidth(width: number): number {
  return Math.max(1, Math.min(480, width - 32))
}

export function largeDialogHeight(width: number, height: number): number {
  return Math.max(1, Math.min(width < 600 ? 640 : 800, height * (width < 600 ? 0.78 : 0.85)))
}

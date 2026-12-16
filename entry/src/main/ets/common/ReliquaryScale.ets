/** Windows uses the unformatted score, rounds midpoint ties to even, then clamps the color scale. */
export class ReliquaryScale {
  static known(amount: number, rolls: boolean = false): boolean {
    return Number.isFinite(amount) && amount >= 0 && (!rolls || Number.isSafeInteger(amount));
  }

  static ratio(amount: number, total: boolean = false, rolls: boolean = false): number {
    if (!ReliquaryScale.known(amount, rolls)) { return 0; }
    // The caller supplies its actual count. Backpack upgrades can be zero, character rolls include the initial stat.
    if (rolls) { return (Math.min(6, Math.max(1, amount)) - 1) / 5; }
    const maximum: number = total ? 100 : 50;
    const lower: number = Math.floor(amount);
    const rounded: number = amount - lower === 0.5 && lower % 2 === 0 ? lower : Math.round(amount);
    return Math.min(maximum, rounded) / maximum;
  }
}

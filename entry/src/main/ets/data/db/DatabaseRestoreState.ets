/** A restore can recreate identical archive IDs, timestamps and counts with different detail rows. */
export class DatabaseRestoreState {
  private static replacing: boolean = false;
  private static revision: number = 0;

  /** Negative versions never authorize work. Rollback leaves previously published rows valid. */
  static version(): number { return DatabaseRestoreState.replacing ? -1 : DatabaseRestoreState.revision; }

  static current(version: number): boolean {
    return version >= 0 && version === DatabaseRestoreState.version();
  }

  static begin(): void { DatabaseRestoreState.replacing = true; }

  static finish(committed: boolean): void {
    if (committed) { DatabaseRestoreState.revision++; }
    DatabaseRestoreState.replacing = false;
  }
}

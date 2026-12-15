/** A device-local, read-only group. It is never a game account or an authorization to refresh. */
export class ChallengeArchive {
  readonly kind: string;
  readonly uid: string;
  readonly region: string;
  readonly count: number;

  constructor(kind: string, uid: string, region: string, count: number) {
    this.kind = kind;
    this.uid = uid;
    this.region = region;
    this.count = count;
  }
}

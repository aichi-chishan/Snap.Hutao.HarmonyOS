/** Copyable state for one foreground update. settled=false means ownership is still draining. */
export class GameDataUpdateStatus {
  id: number = 0;
  automatic: boolean = false;
  state: string = 'idle';
  done: number = 0;
  total: number = 0;
  current: string = '';
  /** Bytes counted only after staging readback. Reused bytes are part of this total. */
  bytes: number = 0;
  reusedFiles: number = 0;
  reusedBytes: number = 0;
  activeFiles: number = 0;
  error: string = '';
  canCancel: boolean = false;
  settled: boolean = true;
}

/** Imported targets keep the source item rows. Material demand is never recomputed while copying a project. */
export class WindowsMaterial {
  id: number = 0;
  count: number = 0;
  finished: boolean = false;
  name: string = '';
  icon: string = '';
}

export class WindowsGoal {
  avatar: boolean = false;
  itemId: number = 0;
  current: number = 0;
  target: number = 0;
  promoting: boolean = false;
  // Alternating current/target values in A, E, Q order.
  talents: number[] = [];
  materials: WindowsMaterial[] = [];
  name: string = '';
  icon: string = '';
  input: string = '';
}

export class WindowsProject {
  goals: WindowsGoal[] = [];
  inventory: Map<number, number> = new Map<number, number>();
  materialCount: number = 0;
  finished: number = 0;
  incomplete: number = 0;
}

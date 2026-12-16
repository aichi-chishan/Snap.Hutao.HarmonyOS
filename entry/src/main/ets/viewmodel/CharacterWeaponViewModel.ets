import { DetailedWeapon } from '../model/CharacterData';
import { CharacterWeaponDisplay, CharacterWeaponService } from '../service/CharacterWeaponService';

@Observed
export class CharacterWeaponViewModel {
  display: CharacterWeaponDisplay = new CharacterWeaponDisplay();
  loading: boolean = false;
  private request: number = 0;

  invalidate(): void {
    this.request++;
    this.loading = false;
    this.display = new CharacterWeaponDisplay();
  }

  async load(weapon: DetailedWeapon): Promise<void> {
    const request: number = ++this.request;
    this.display = new CharacterWeaponDisplay(weapon);
    this.loading = this.display.id > 0;
    if (!this.loading) { return; }
    const service: CharacterWeaponService = new CharacterWeaponService();
    const next: CharacterWeaponDisplay = await service.resolve(weapon, (): boolean => request === this.request);
    if (request === this.request) { this.display = next; this.loading = false; }
  }
}

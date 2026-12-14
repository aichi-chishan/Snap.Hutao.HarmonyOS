import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { DailyNoteRecord, DailyNoteRepo } from '../data/repo/DailyNoteRepo';
import { BackgroundTaskGuard } from '../model/BackgroundTask';
import { DailyNoteReminder, DailyNoteReminderPlan } from '../model/DailyNoteReminderPlan';

/** 系统代理提醒。每次替换以数据库中最近的快照和阈值为准，系统接口调用按顺序完成。 */
export class DailyNoteReminderService {
  static readonly ENABLED_KEY: string = 'dailynote.agent_enabled';
  static readonly ERROR_KEY: string = 'dailyNoteReminderError';
  private static readonly PREFIX: string = 'daily-note:';
  private static readonly pending: Map<string, number> = new Map<string, number>();
  private static revision: number = 0;
  private static tail: Promise<void> = Promise.resolve();

  static isEnabled(): boolean {
    return PreferencesStore.getBool(DailyNoteReminderService.ENABLED_KEY, false);
  }

  private static enqueue(action: () => Promise<void>): Promise<void> {
    const work: Promise<void> = DailyNoteReminderService.tail.then(action);
    DailyNoteReminderService.tail = work.catch((): void => {});
    return work;
  }

  static async setEnabled(enabled: boolean): Promise<void> {
    if (enabled && !canIUse('SystemCapability.Notification.ReminderAgent')) {
      throw new Error('此设备不支持系统代理提醒');
    }
    PreferencesStore.setBool(DailyNoteReminderService.ENABLED_KEY, enabled);
    if (!enabled) { await DailyNoteReminderService.invalidate(DailyNoteReminderService.PREFIX); }
    AppStorage.setOrCreate<string>(DailyNoteReminderService.ERROR_KEY, '');
  }

  static async cancelUser(userId: number): Promise<void> {
    await DailyNoteReminderService.invalidate(`${DailyNoteReminderService.PREFIX}${userId}:`);
  }

  static async cancelUid(userId: number, uid: string): Promise<void> {
    await DailyNoteReminderService.invalidate(`${DailyNoteReminderService.PREFIX}${userId}:${uid}:`);
  }

  /** 先同步使排队和正在发布的工作失效，再等系统返回，避免取消后旧请求重新发布。 */
  private static invalidate(prefix: string): Promise<void> {
    for (const key of DailyNoteReminderService.pending.keys()) {
      if (key.startsWith(prefix)) { DailyNoteReminderService.pending.delete(key); }
    }
    return DailyNoteReminderService.enqueue((): Promise<void> => DailyNoteReminderService.cancelPrefix(prefix));
  }

  private static async cancelIds(ids: number[]): Promise<void> {
    let failures: number = 0;
    for (const id of ids) {
      try { await reminderAgentManager.cancelReminder(id); }
      catch (_) { failures++; }
    }
    if (failures > 0) { throw new Error(`有 ${failures} 条系统提醒未能取消，请重试`); }
  }

  private static async cancelPrefix(prefix: string): Promise<void> {
    if (!canIUse('SystemCapability.Notification.ReminderAgent')) { return; }
    const existing: reminderAgentManager.ReminderInfo[] = await reminderAgentManager.getAllValidReminders();
    const ids: number[] = [];
    for (const reminder of existing) {
      if ((reminder.reminderReq.groupId ?? '').startsWith(prefix)) { ids.push(reminder.reminderId); }
    }
    await DailyNoteReminderService.cancelIds(ids);
  }

  static async sync(userId: number, uid: string, guard?: BackgroundTaskGuard): Promise<void> {
    if (!DailyNoteReminderService.isEnabled() || !PreferencesStore.getTrackedUids(userId).includes(uid)) { return; }
    if (!canIUse('SystemCapability.Notification.ReminderAgent')) {
      throw new Error('此设备不支持系统代理提醒');
    }
    const prefix: string = `${DailyNoteReminderService.PREFIX}${userId}:${uid}:`;
    const ticket: number = ++DailyNoteReminderService.revision;
    DailyNoteReminderService.pending.set(prefix, ticket);
    const current = (): boolean => DailyNoteReminderService.pending.get(prefix) === ticket &&
      DailyNoteReminderService.isEnabled() && PreferencesStore.getBackupJournal().length === 0 &&
      PreferencesStore.getTrackedUids(userId).includes(uid);
    const active = async (): Promise<boolean> => current() && (guard === undefined || await guard.isActive()) && current();
    try {
      await DailyNoteReminderService.enqueue(async (): Promise<void> => {
        if (!await active()) { return; }
        const record: DailyNoteRecord | undefined = await DailyNoteRepo.get(userId, uid);
        if (!await active()) { return; }
        await DailyNoteReminderService.cancelPrefix(prefix);
        if (record === undefined || !current()) { return; }
        const now: number = Date.now();
        const plans: DailyNoteReminder[] = DailyNoteReminderPlan.build(record.note, record.notifyFlags,
          record.resinNotifyThreshold, record.homeCoinNotifyThreshold, now);
        if (plans.length > 0 && !await notificationManager.isNotificationEnabled()) {
          if (!current()) { return; }
          throw new Error('请先授权系统通知，再启用代理提醒');
        }
        const issued: number[] = [];
        let complete: boolean = false;
        try {
          for (const plan of plans) {
            if (!current()) { return; }
            const seconds: number = Math.ceil((plan.targetMs - Date.now()) / 1000);
            if (seconds <= 0) { continue; }
            const id: number = await DailyNoteReminderService.publish(userId, uid, prefix, plan, seconds);
            issued.push(id);
          }
          if (!await active()) { return; }
          complete = true;
          AppStorage.setOrCreate<string>(DailyNoteReminderService.ERROR_KEY, '');
        } finally {
          if (!complete) { await DailyNoteReminderService.cancelIds(issued); }
        }
      });
    } finally {
      if (DailyNoteReminderService.pending.get(prefix) === ticket) { DailyNoteReminderService.pending.delete(prefix); }
    }
  }

  private static async publish(userId: number, uid: string, prefix: string, plan: DailyNoteReminder,
    seconds: number): Promise<number> {
    const request: reminderAgentManager.ReminderRequestTimer = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
      triggerTimeInSeconds: seconds,
      title: `UID ${uid} · ${plan.title}`,
      content: '根据上次便笺估算，打开应用刷新最新状态。',
      expiredContent: '打开应用查看最新便笺。',
      ringDuration: 0,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION,
      notificationId: DailyNoteReminderPlan.notificationId(userId, uid, plan.kind, true),
      groupId: `${prefix}${plan.kind}`,
      wantAgent: { pkgName: 'com.example.snaphutaoharmonyos', abilityName: 'EntryAbility' },
    };
    try {
      return await reminderAgentManager.publishReminder(request);
    } catch (e) {
      const error: BusinessError = e as BusinessError;
      const reason: string = error.code === 1700002 ? '系统提醒数量已达上限' :
        (error.code === 201 || error.code === 1700001 ? '系统未授予提醒权限' : error.message);
      throw new Error(`代理提醒未发布：${reason}（${error.code}）`);
    }
  }
}

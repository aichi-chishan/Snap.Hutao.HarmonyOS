export enum AiProtocol {
  ChatCompletions = 0,
  Responses = 1,
  Anthropic = 2
}

export class AiModelProfile {
  id: string = '';
  name: string = '';
  model: string = '';
  temperature?: number;
  topP?: number;
  maxInputTokens?: number;
  maxContextTokens?: number;
  maxOutputTokens?: number;
  reasoningEffort: string = '';
  /** -1 uses the provider default. */
  thinking: number = -1;
  omitReasoningEffortWhenThinkingDisabled: boolean = true;
}

export class AiProviderProfile {
  id: string = '';
  name: string = '';
  protocol: AiProtocol = AiProtocol.ChatCompletions;
  endpoint: string = '';
  models: AiModelProfile[] = [];
  modelId: string = '';
}

export class AiWorkspaceSettings {
  providers: AiProviderProfile[] = [];
  providerId: string = '';
  userName: string = '';
  systemPrompt: string = '';
  maximumIterations: number = 500;
}

export class AiToolCall {
  id: string = '';
  name: string = '';
  argumentsJson: string = '';
  result?: string;
  rejected: boolean = false;
}

export class AiTokenUsage {
  total: number = 0;
  input: number = 0;
  output: number = 0;
  reasoning: number = 0;
  cached: number = 0;
  reported: boolean = false;

  static count(value: Object | undefined, fallback: number = 0): number {
    if (typeof value !== 'number' && !(typeof value === 'string' && /^\d+$/.test(value))) { return fallback; }
    const count: number = Number(value);
    return Number.isSafeInteger(count) && count >= 0 ? count : fallback;
  }

  static totalOf(usage: AiTokenUsage | undefined): number {
    return AiTokenUsage.count(usage?.total) ||
      AiTokenUsage.count(AiTokenUsage.count(usage?.input) + AiTokenUsage.count(usage?.output));
  }

  static restored(value: AiTokenUsage | undefined): AiTokenUsage {
    const usage: AiTokenUsage = new AiTokenUsage();
    usage.total = AiTokenUsage.count(value?.total);
    usage.input = AiTokenUsage.count(value?.input);
    usage.output = AiTokenUsage.count(value?.output);
    usage.cached = AiTokenUsage.count(value?.cached);
    usage.reasoning = AiTokenUsage.count(value?.reasoning);
    usage.reported = value?.reported === true || AiTokenUsage.totalOf(usage) > 0;
    return usage;
  }
}

export class AiConversationMessage {
  role: string = 'user';
  text: string = '';
  toolCalls: AiToolCall[] = [];
  usage: AiTokenUsage = new AiTokenUsage();
  /** The originating API may require its signed or encrypted reasoning items on replay. */
  reasoningItems: Object[] = [];
  reasoningText: string = '';

  constructor(role: string = 'user', text: string = '') {
    this.role = role;
    this.text = text;
  }

  static publicReasoning(items: Object[]): string {
    const text: string[] = [];
    for (const item of items) {
      const part: Record<string, Object> = item as Record<string, Object>;
      if (part['type'] === 'thinking' && typeof part['thinking'] === 'string') {
        text.push(part['thinking'] as string);
      } else if (part['type'] === 'reasoning' && Array.isArray(part['summary'])) {
        for (const summary of part['summary'] as Record<string, Object>[]) {
          if (summary !== null && summary['type'] === 'summary_text' && typeof summary['text'] === 'string') {
            text.push(summary['text'] as string);
          }
        }
      }
    }
    return text.filter((part: string): boolean => part.length > 0).join('\n\n');
  }
}

/** Counts the stored conversation. Tool results live on their originating calls in the local format. */
export class AiConversationStatistics {
  messages: number = 0;
  contents: number = 0;
  texts: number = 0;
  summaries: number = 0;
  calls: number = 0;
  results: number = 0;
  usage: AiTokenUsage = new AiTokenUsage();

  add(message: AiConversationMessage, hasSummary: boolean): void {
    this.messages++;
    if (message.text.length > 0) { this.texts++; this.contents++; }
    if (hasSummary) { this.summaries++; this.contents++; }
    for (const call of message.toolCalls) {
      this.calls++;
      this.contents++;
      if (call.result !== undefined) { this.results++; this.contents++; }
    }
    const usage: AiTokenUsage | undefined = message.usage;
    const total: number = AiTokenUsage.totalOf(usage);
    if (usage === undefined || (!usage.reported && total === 0)) { return; }
    this.contents++;
    this.usage.reported = true;
    this.usage.total = AiTokenUsage.count(this.usage.total + total, this.usage.total);
    this.usage.input = AiTokenUsage.count(this.usage.input + AiTokenUsage.count(usage.input), this.usage.input);
    this.usage.output = AiTokenUsage.count(this.usage.output + AiTokenUsage.count(usage.output), this.usage.output);
    this.usage.reasoning = AiTokenUsage.count(this.usage.reasoning + AiTokenUsage.count(usage.reasoning), this.usage.reasoning);
    this.usage.cached = AiTokenUsage.count(this.usage.cached + AiTokenUsage.count(usage.cached), this.usage.cached);
  }
}

export class AiConversation {
  id: string = '';
  title: string = '';
  updatedAt: number = 0;
  providerId: string = '';
  modelId: string = '';
  snapshot: string = '';
  messages: AiConversationMessage[] = [];

  /** Missing optional fields from earlier builds get defaults. A broken turn must not be replayed partially. */
  static restore(text: string, expectedId: string): AiConversation | undefined {
    const record: AiConversation = JSON.parse(text) as AiConversation;
    if (!record || record.id !== expectedId || !Array.isArray(record.messages)) { return undefined; }
    record.updatedAt = Number.isSafeInteger(record.updatedAt) ? record.updatedAt : 0;
    record.title = typeof record.title === 'string' && record.title ? record.title : '新会话';
    record.snapshot = record.snapshot ?? '';
    record.providerId = record.providerId ?? '';
    record.modelId = record.modelId ?? '';
    if (typeof record.snapshot !== 'string' || typeof record.providerId !== 'string' ||
      typeof record.modelId !== 'string') { return undefined; }
    for (const message of record.messages) {
      if (!message || (message.role !== 'user' && message.role !== 'assistant')) { return undefined; }
      message.text = message.text ?? '';
      message.toolCalls = message.toolCalls ?? [];
      message.reasoningItems = message.reasoningItems ?? [];
      message.reasoningText = message.reasoningText ?? '';
      if (typeof message.text !== 'string' || typeof message.reasoningText !== 'string' ||
        !Array.isArray(message.toolCalls) || !Array.isArray(message.reasoningItems) ||
        message.reasoningItems.some((item: Object): boolean => item === null ||
          typeof item !== 'object' || Array.isArray(item))) { return undefined; }
      for (const call of message.toolCalls) {
        if (!call || typeof call.id !== 'string' || !call.id || typeof call.name !== 'string' || !call.name ||
          typeof call.argumentsJson !== 'string' || (call.result !== undefined && typeof call.result !== 'string') ||
          (call.rejected !== undefined && typeof call.rejected !== 'boolean')) { return undefined; }
        call.rejected = call.rejected === true;
      }
      message.usage = AiTokenUsage.restored(message.usage);
    }
    return record;
  }
}

export class AiRequestCancellation {
  cancelled: boolean = false;
  private abort?: () => void;

  setAbort(abort?: () => void): void {
    this.abort = abort;
    if (this.cancelled) { abort?.(); }
  }

  cancel(): void {
    this.cancelled = true;
    this.abort?.();
  }
}

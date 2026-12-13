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
          if (summary['type'] === 'summary_text' && typeof summary['text'] === 'string') {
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

// Messagerie URCA : portage de Services/Mail/MailService.swift. Le réseau (CAS, Roundcube) est côté Rust,
// avec l'identifiant URCA enregistré pour Moodle (même compte CAS).
import {
  call,
  errorKind,
  errorMessage,
  type ComposeAttachment,
  type MailAttachment,
  type MailBootstrap,
  type MailComposeMode,
  type MailDraft,
  type MailFolder,
  type MailListPage,
  type MailMessage,
  type MailSummary
} from '$lib/api';
import { notify } from '$lib/notify';

type Status = { kind: 'disconnected' } | { kind: 'connecting' } | { kind: 'connected' } | { kind: 'failed'; message: string };

export const summaryId = (s: { uid: number; mailbox: string }) => `${s.mailbox}#${s.uid}`;
export function peopleText(summary: MailSummary): string {
  const names = summary.people.map((p) => p.name || p.email).filter(Boolean);
  return names.length ? names.join(', ') : '(sans expéditeur)';
}
export const displayAddress = (a: { name: string; email: string }) => a.name || a.email;
export const formattedAddress = (a: { name: string; email: string }) =>
  !a.email ? a.name : !a.name || a.name === a.email ? a.email : `${a.name} <${a.email}>`;

class MailService {
  status: Status = $state({ kind: 'disconnected' });
  folders: MailFolder[] = $state([]);
  unread: Record<string, number> = $state({});
  quotaPercent: number | null = $state(null);
  quotaText: string | null = $state(null);

  mailbox = $state('INBOX');
  /** Première page de la boîte de réception, gardée à jour pour le tableau de bord. */
  recentInbox: MailSummary[] = $state([]);
  lastCheck: number | null = $state(null);
  messages: MailSummary[] = $state([]);
  totalCount = $state(0);
  pageCount = $state(1);
  page = $state(1);
  isLoadingList = $state(false);
  isLoadingMore = $state(false);
  searchText = $state('');
  private searchId: string | null = null;

  selectedId: string | null = $state(null);
  openMessage: MailMessage | null = $state(null);
  isLoadingMessage = $state(false);
  messageError: string | null = $state(null);
  toast: { message: string; id: number } | null = $state(null);
  busyAttachments: Set<string> = $state(new Set());
  /** Feuille de rédaction ouverte. */
  compose: { mode: MailComposeMode; id: number } | null = $state(null);

  /** Identifiant URCA en service (celui de Moodle). */
  private account: string | null = null;
  private listToken = 0;
  private messageToken = 0;
  private searchTimer: ReturnType<typeof setTimeout> | null = null;
  private toastTimer: ReturnType<typeof setTimeout> | null = null;
  /** Plus grand UID connu de la boîte de réception (détection des nouveaux messages). */
  private newestInboxUid: number | null = null;

  get isConnected() {
    return this.status.kind === 'connected';
  }
  get inboxUnread() {
    return this.unread['INBOX'] ?? 0;
  }
  get currentFolder() {
    return this.folders.find((f) => f.id === this.mailbox) ?? null;
  }
  get canLoadMore() {
    return this.page < this.pageCount;
  }
  roleId(role: MailFolder['role']) {
    return this.folders.find((f) => f.role === role)?.id ?? null;
  }
  get selectedSummary() {
    return this.messages.find((m) => summaryId(m) === this.selectedId) ?? null;
  }

  // MARK: Connexion

  /** À appeler quand l'identifiant URCA change (connexion, changement de compte ou déconnexion Moodle). */
  async syncCredentials(account: string | null) {
    if (account === this.account) return;
    this.account = account;
    this.reset();
    if (account) await this.connect();
    else this.status = { kind: 'disconnected' };
  }

  async connect() {
    if (!this.account) {
      this.status = { kind: 'disconnected' };
      return;
    }
    this.status = { kind: 'connecting' };
    try {
      const bootstrap = await call<MailBootstrap>('mail_connect');
      this.folders = bootstrap.folders;
      this.quotaPercent = bootstrap.quotaPercent;
      this.quotaText = bootstrap.quotaText;
      this.status = { kind: 'connected' };
      await this.refreshUnread();
      await this.loadList();
    } catch (error) {
      this.status = { kind: 'failed', message: errorMessage(error) };
    }
  }

  private reset() {
    this.folders = [];
    this.unread = {};
    this.messages = [];
    this.recentInbox = [];
    this.lastCheck = null;
    this.openMessage = null;
    this.selectedId = null;
    this.mailbox = 'INBOX';
    this.searchText = '';
    this.searchId = null;
    this.newestInboxUid = null;
  }

  /** Relève toutes les 2 minutes : compteurs, nouveaux messages de la boîte de réception, notification. */
  runPeriodically(intervalMs = 120_000) {
    setInterval(() => {
      if (!this.isConnected) return;
      void this.refreshUnread().then(() => this.checkNewMail());
    }, intervalMs);
  }

  // MARK: Liste

  selectMailbox(id: string) {
    if (id === this.mailbox && !this.searchText) return;
    this.mailbox = id;
    this.searchText = '';
    this.searchId = null;
    this.select(null);
    void this.loadList();
  }

  /** Ouvre un message de la boîte de réception (depuis le tableau de bord). */
  reveal(summary: MailSummary) {
    if (this.mailbox !== 'INBOX' || this.searchText) {
      this.mailbox = 'INBOX';
      this.searchText = '';
      this.searchId = null;
      this.messages = this.recentInbox;
      void this.loadList();
    }
    this.select(summaryId(summary));
  }

  search(text: string) {
    const trimmed = text.trim();
    if (trimmed === this.searchText) return;
    this.searchText = trimmed;
    this.searchId = null;
    if (this.searchTimer) clearTimeout(this.searchTimer);
    this.searchTimer = setTimeout(() => void this.loadList(), 350);
  }

  async reload() {
    await this.refreshUnread();
    await this.loadList();
  }

  async loadList() {
    const token = ++this.listToken;
    this.isLoadingList = true;
    const box = this.mailbox;
    const query = this.searchText;
    try {
      const result = await call<MailListPage>('mail_list', { mailbox: box, page: 1, query, searchId: null });
      if (token !== this.listToken || box !== this.mailbox || query !== this.searchText) return;
      this.apply(result, true);
      if (box === 'INBOX' && !query) {
        this.recentInbox = result.messages;
        this.lastCheck = Date.now();
        this.newestInboxUid = Math.max(this.newestInboxUid ?? 0, ...result.messages.map((m) => m.uid));
      }
      if (this.selectedId && !this.messages.some((m) => summaryId(m) === this.selectedId)) this.select(null);
    } catch (error) {
      this.show(error);
    } finally {
      if (token === this.listToken) this.isLoadingList = false;
    }
  }

  async loadMore() {
    if (!this.canLoadMore || this.isLoadingMore || this.isLoadingList) return;
    this.isLoadingMore = true;
    const box = this.mailbox;
    try {
      const result = await call<MailListPage>('mail_list', { mailbox: box, page: this.page + 1, query: this.searchText, searchId: this.searchId });
      if (box === this.mailbox) this.apply(result, false);
    } catch (error) {
      this.show(error);
    } finally {
      this.isLoadingMore = false;
    }
  }

  private apply(result: MailListPage, replacing: boolean) {
    if (replacing) {
      this.messages = result.messages;
    } else {
      const known = new Set(this.messages.map(summaryId));
      this.messages = [...this.messages, ...result.messages.filter((m) => !known.has(summaryId(m)))];
    }
    this.totalCount = result.totalCount;
    this.pageCount = result.pageCount;
    this.page = result.page;
    this.searchId = result.searchId;
    this.unread = { ...this.unread, ...result.unread };
    if (result.quotaPercent !== null) {
      this.quotaPercent = result.quotaPercent;
      this.quotaText = result.quotaText;
    }
  }

  async refreshUnread() {
    try {
      const counts = await call<Record<string, number>>('mail_unread');
      this.unread = { ...this.unread, ...counts };
    } catch {
      // Compteurs inchangés : la prochaine relève réessaiera.
    }
  }

  private async checkNewMail() {
    let result: MailListPage;
    try {
      result = await call<MailListPage>('mail_list', { mailbox: 'INBOX', page: 1, query: null, searchId: null });
    } catch {
      return;
    }
    const previous = this.newestInboxUid;
    const fresh = result.messages.filter((m) => !m.isSeen && previous !== null && m.uid > previous);
    this.newestInboxUid = Math.max(previous ?? 0, ...result.messages.map((m) => m.uid));
    this.recentInbox = result.messages;
    this.lastCheck = Date.now();
    if (this.mailbox === 'INBOX' && !this.searchText && !this.isLoadingList) {
      const selected = this.selectedId;
      this.apply(result, true);
      if (selected && !this.messages.some((m) => summaryId(m) === selected)) this.select(null);
    }
    if (fresh.length && !document.hasFocus()) {
      const first = fresh[0];
      if (fresh.length === 1) void notify(peopleText(first), first.subject || '(sans objet)');
      else void notify('Messagerie URCA', `${fresh.length} nouveaux messages`);
    }
  }

  // MARK: Message ouvert

  select(id: string | null) {
    if (id === this.selectedId) return;
    this.selectedId = id;
    this.messageError = null;
    const summary = this.selectedSummary;
    if (!summary) {
      this.openMessage = null;
      this.messageToken++;
      return;
    }
    void this.load(summary, false);
  }

  loadRemoteContent() {
    const summary = this.selectedSummary;
    if (summary) void this.load(summary, true);
  }

  private async load(summary: MailSummary, allowRemote: boolean) {
    const token = ++this.messageToken;
    const id = summaryId(summary);
    this.isLoadingMessage = true;
    try {
      const message = await call<MailMessage>('mail_message', { uid: summary.uid, mailbox: summary.mailbox, allowRemote });
      if (token !== this.messageToken || this.selectedId !== id) return;
      this.openMessage = message;
      if (!summary.isSeen) {
        this.update(id, (s) => (s.isSeen = true));
        this.unread = { ...this.unread, [summary.mailbox]: Math.max(0, (this.unread[summary.mailbox] ?? 1) - 1) };
      }
    } catch (error) {
      if (token !== this.messageToken || this.selectedId !== id) return;
      this.openMessage = null;
      this.messageError = errorMessage(error);
    } finally {
      if (token === this.messageToken) this.isLoadingMessage = false;
    }
  }

  private update(id: string, change: (summary: MailSummary) => void) {
    for (const list of [this.messages, this.recentInbox]) {
      const found = list.find((m) => summaryId(m) === id);
      if (found) change(found);
    }
  }

  // MARK: Actions

  async toggleSeen(summary: MailSummary) {
    const id = summaryId(summary);
    const seen = !summary.isSeen;
    this.update(id, (s) => (s.isSeen = seen));
    this.unread = { ...this.unread, [summary.mailbox]: Math.max(0, (this.unread[summary.mailbox] ?? 0) + (seen ? -1 : 1)) };
    try {
      await call('mail_mark', { uids: [summary.uid], mailbox: summary.mailbox, flag: seen ? 'read' : 'unread' });
    } catch (error) {
      this.update(id, (s) => (s.isSeen = !seen));
      this.show(error);
    }
  }

  async toggleFlag(summary: MailSummary) {
    const id = summaryId(summary);
    const flagged = !summary.isFlagged;
    this.update(id, (s) => (s.isFlagged = flagged));
    try {
      await call('mail_mark', { uids: [summary.uid], mailbox: summary.mailbox, flag: flagged ? 'flagged' : 'unflagged' });
    } catch (error) {
      this.update(id, (s) => (s.isFlagged = !flagged));
      this.show(error);
    }
  }

  async move(summary: MailSummary, target: string) {
    if (target === summary.mailbox) return;
    const ok = await this.removing(summary, () => call('mail_move', { uids: [summary.uid], mailbox: summary.mailbox, target }));
    if (ok) this.flash(`Déplacé vers « ${this.folders.find((f) => f.id === target)?.name ?? target} »`);
  }

  /** Hors corbeille : déplacement vers la corbeille. Dans la corbeille ou les indésirables : suppression définitive. */
  async delete(summary: MailSummary) {
    const trash = this.roleId('trash');
    if (trash && summary.mailbox !== trash && summary.mailbox !== this.roleId('junk')) {
      const ok = await this.removing(summary, () => call('mail_move', { uids: [summary.uid], mailbox: summary.mailbox, target: trash }));
      if (ok) this.flash('Placé dans la corbeille');
    } else {
      const ok = await this.removing(summary, () => call('mail_delete', { uids: [summary.uid], mailbox: summary.mailbox }));
      if (ok) this.flash('Supprimé définitivement');
    }
  }

  /** Retire la ligne tout de suite, la remet si le serveur refuse ; sélectionne la suivante. */
  private async removing(summary: MailSummary, operation: () => Promise<unknown>): Promise<boolean> {
    const id = summaryId(summary);
    const index = this.messages.findIndex((m) => summaryId(m) === id);
    if (index < 0) return false;
    const wasSelected = this.selectedId === id;
    this.messages = this.messages.filter((m) => summaryId(m) !== id);
    this.recentInbox = this.recentInbox.filter((m) => summaryId(m) !== id);
    this.totalCount = Math.max(0, this.totalCount - 1);
    if (!summary.isSeen) this.unread = { ...this.unread, [summary.mailbox]: Math.max(0, (this.unread[summary.mailbox] ?? 1) - 1) };
    if (wasSelected) {
      const next = this.messages[index] ?? this.messages[this.messages.length - 1];
      this.selectedId = null;
      this.select(next ? summaryId(next) : null);
    }
    try {
      await operation();
      await this.refreshUnread();
      return true;
    } catch (error) {
      const restored = [...this.messages];
      restored.splice(Math.min(index, restored.length), 0, summary);
      this.messages = restored;
      this.totalCount += 1;
      this.show(error);
      return false;
    }
  }

  async download(attachment: MailAttachment, message: MailMessage, open: boolean) {
    this.busyAttachments = new Set([...this.busyAttachments, attachment.part]);
    try {
      const path = await call<string>('mail_attachment', {
        uid: message.uid,
        mailbox: message.mailbox,
        part: attachment.part,
        name: attachment.name,
        open
      });
      if (!open) this.flash(`« ${path.split(/[\\/]/).pop()} » enregistré dans Téléchargements`);
    } catch (error) {
      this.show(error);
    } finally {
      const next = new Set(this.busyAttachments);
      next.delete(attachment.part);
      this.busyAttachments = next;
    }
  }

  // MARK: Rédaction

  openCompose(mode: MailComposeMode) {
    this.compose = { mode, id: Date.now() };
  }

  composeDraft(mode: MailComposeMode) {
    return call<MailDraft>('mail_compose', { mode });
  }

  attach(path: string, draft: MailDraft) {
    return call<ComposeAttachment>('mail_attach', { path, composeId: draft.composeId, maxSize: draft.maxFileSize });
  }

  removeAttachment(attachment: ComposeAttachment, draft: MailDraft) {
    return call('mail_remove_attachment', { id: attachment.id, composeId: draft.composeId });
  }

  async send(draft: MailDraft) {
    await call('mail_send', { draft, saveOnly: false });
    this.flash('Message envoyé');
    void this.reload();
  }

  async saveDraft(draft: MailDraft): Promise<string | null> {
    const id = await call<string | null>('mail_send', { draft, saveOnly: true });
    this.flash('Brouillon enregistré');
    return id;
  }

  async autocomplete(text: string): Promise<string[]> {
    try {
      return await call<string[]>('mail_autocomplete', { text });
    } catch {
      return [];
    }
  }

  // MARK: Retour visuel

  flash(message: string) {
    this.toast = { message, id: Date.now() };
    if (this.toastTimer) clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => (this.toast = null), 3000);
  }

  private show(error: unknown) {
    if (errorKind(error) === 'rejected') this.status = { kind: 'failed', message: errorMessage(error) };
    this.flash(errorMessage(error));
  }
}

export const mail = new MailService();

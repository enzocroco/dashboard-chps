#if DEBUG
import AppKit
import Foundation

/// `--mail-selftest` : vérification en lecture seule du client Roundcube (aucun contenu affiché, aucun envoi).
enum MailSelfTest {
    static func runIfRequested() {
        if CommandLine.arguments.contains("--vpn-selftest") {
            Task { @MainActor in
                let id = EduVPN.serviceID()
                log("eduvpn app=\(EduVPN.appURL != nil) service=\(id != nil) status=\(EduVPN.status())")
                let reachable = await ThorClient().isReachable()
                log("thor joignable=\(reachable)")
                exit(0)
            }
            return
        }
        guard CommandLine.arguments.contains("--mail-selftest") else { return }
        Task.detached {
            await run()
            exit(0)
        }
    }

    private static func log(_ text: String) {
        FileHandle.standardError.write(Data("[mail-selftest] \(text)\n".utf8))
    }

    static func run() async {
        guard let data = Keychain.load(account: "moodle.cas"),
              let credentials = try? JSONDecoder().decode(MoodleCredentials.self, from: data) else {
            log("pas d'identifiants"); return
        }
        let client = RoundcubeClient()
        await client.use(credentials)
        do {
            let boot = try await client.connect()
            log("dossiers=\(boot.folders.count) roles=\(boot.folders.map(\.role.rawValue)) quota=\(boot.quotaPercent.map(String.init) ?? "-")")
            let unread = try await client.unreadCounts()

            log("unread dossiers=\(unread.count) inbox>0=\((unread["INBOX"] ?? 0) > 0)")
            let page = try await client.list(mailbox: "INBOX", page: 1, query: nil, searchID: nil)
            let sample = page.messages
            log("liste=\(sample.count) total=\(page.totalCount) pages=\(page.pageCount) sansSujet=\(sample.filter { $0.subject.isEmpty }.count) sansPersonne=\(sample.filter { $0.people.isEmpty }.count) avecEmail=\(sample.filter { $0.people.first?.email.contains("@") == true }.count) lus=\(sample.filter(\.isSeen).count) pj=\(sample.filter(\.hasAttachment).count) dates=\(sample.filter { !$0.dateText.isEmpty }.count)")
            log("quota=\(page.quotaPercent.map(String.init) ?? "-")")
            let page2 = try await client.list(mailbox: "INBOX", page: 2, query: nil, searchID: nil)
            log("page2=\(page2.messages.count) page=\(page2.page) recouvrement=\(Set(page2.messages.map(\.uid)).intersection(sample.map(\.uid)).count)")
            let search = try await client.list(mailbox: "INBOX", page: 1, query: "univ", searchID: nil)
            log("recherche=\(search.messages.count) total=\(search.totalCount) searchID=\(search.searchID != nil)")
            if let read = sample.first(where: { $0.isSeen && $0.hasAttachment }) ?? sample.first(where: \.isSeen) {
                let message = try await client.message(uid: read.uid, mailbox: "INBOX", allowRemote: false)
                log("message sujet=\(!message.subject.isEmpty) from=\(message.from.count) fromEmail=\(message.from.first?.email.contains("@") == true) to=\(message.to.count) date=\(!message.dateText.isEmpty) corps=\(message.bodyHTML.count) pj=\(message.attachments.count) pjAttendue=\(read.hasAttachment) imgBloquees=\(message.hasBlockedRemoteContent)")
            }
            let draft = try await client.compose(.new())
            log("compose id=\(!draft.composeID.isEmpty) identites=\(draft.identities.count) html=\(draft.quoteIsHTML) champs=\(draft.formFields.map(\.0).sorted()) max=\(draft.maxFileSize)")
            let suggestions = try await client.autocomplete("ma")
            log("autocomplete=\(suggestions.count)")
        } catch {
            log("ERREUR \(error.localizedDescription)")
        }
    }
}
#endif

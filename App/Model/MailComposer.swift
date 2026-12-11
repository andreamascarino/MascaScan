import AppKit

/// Apre una nuova email nel programma di posta predefinito con i file già allegati,
/// attraverso il servizio di condivisione di sistema «Componi email».
@MainActor
final class MailComposer: NSObject, @preconcurrency NSSharingServiceDelegate {
    /// Esito negativo da mostrare all'utente: il messaggio è in italiano e pensato per chi non è tecnico.
    typealias FailureHandler = @MainActor (String) -> Void

    private var service: NSSharingService?
    private var onFailure: FailureHandler?

    /// Prepara l'email. Restituisce `false`, senza aprire nulla, se il Mac non ha un servizio di posta
    /// utilizzabile; in quel caso ha già chiamato `onFailure` con la spiegazione.
    @discardableResult
    func compose(attachments: [URL], subject: String, onFailure: @escaping FailureHandler) -> Bool {
        guard !attachments.isEmpty else { return false }
        guard let service = NSSharingService(named: .composeEmail),
              service.canPerform(withItems: attachments) else {
            onFailure(Self.noMailMessage)
            return false
        }
        service.subject = subject
        service.delegate = self
        // Il servizio va tenuto vivo finché l'email non è stata consegnata al programma di posta.
        self.service = service
        self.onFailure = onFailure
        service.perform(withItems: attachments)
        return true
    }

    static let noMailMessage = """
        Su questo Mac non c'è un programma di posta pronto per scrivere un'email. \
        Il file è stato salvato comunque: apri Mail, aggiungi il tuo account di posta e riprova, \
        oppure allega il file a mano.
        """

    // MARK: NSSharingServiceDelegate

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        finish()
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        let nsError = error as NSError
        let cancelled = nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
        let handler = onFailure
        finish()
        // Se l'utente ha chiuso l'email di proposito non è un errore.
        guard !cancelled else { return }
        handler?("Non è stato possibile preparare l'email (\(nsError.localizedDescription)). " +
                 "Il file è stato salvato comunque: puoi allegarlo a mano.")
    }

    private func finish() {
        service?.delegate = nil
        service = nil
        onFailure = nil
    }
}

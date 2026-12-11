import Foundation
import Testing
@testable import MascaScanCore

/// Registra le attese chieste dal motore senza aspettare davvero.
actor SleepRecorder {
    private(set) var durations: [Duration] = []
    func add(_ duration: Duration) { durations.append(duration) }
}

@Suite("Motore eSCL")
struct ESCLScanEngineTests {
    static let host = "HP00110A1B2C3D.local."

    static func device(rs: String? = "eSCL", host: String = host) -> ScannerDevice {
        ScannerDevice(
            id: ScannerID("escl:HP ENVY 6000 series"),
            name: "HP ENVY 6000 series",
            model: "HP ENVY 6000 series",
            protocolKind: .escl,
            endpoint: .network(host: host, port: 80, useTLS: false, resourcePath: rs)
        )
    }

    static let policy = ESCLRetryPolicy(
        busyStateAttempts: 3,
        busyStateDelay: .seconds(2),
        createJobAttempts: 4,
        createJobDelay: .seconds(1),
        maxRetryAfter: .seconds(10),
        nextDocumentAttempts: 5,
        nextDocumentDelay: .seconds(1),
        feederPageDelay: .zero
    )

    static func engine(
        _ server: FakeESCLServer,
        sleeps: SleepRecorder = SleepRecorder(),
        diagnostics: DiagnosticSession? = nil,
        browser: (any ESCLServiceBrowser)? = nil
    ) -> ESCLScanEngine {
        ESCLScanEngine(transport: server, browser: browser, diagnostics: diagnostics, policy: policy, sleep: { await sleeps.add($0) })
    }

    static func collect(_ stream: AsyncThrowingStream<ScanEvent, any Error>) async -> (events: [ScanEvent], error: ScanError?) {
        var events: [ScanEvent] = []
        do {
            for try await event in stream { events.append(event) }
            return (events, nil)
        } catch let error as ScanError {
            return (events, error)
        } catch {
            return (events, .io(String(describing: error)))
        }
    }

    static func run(
        _ config: FakeESCLServer.Config,
        settings: ScanSettings = ScanSettings(source: .flatbed, resolution: 300),
        device: ScannerDevice = device(),
        sleeps: SleepRecorder = SleepRecorder()
    ) async -> (events: [ScanEvent], error: ScanError?, server: FakeESCLServer) {
        let server = FakeESCLServer(host: host, config: config)
        let result = await collect(engine(server, sleeps: sleeps).scan(device, settings: settings))
        return (result.events, result.error, server)
    }

    /// Attende (al massimo circa 5 secondi) che la condizione diventi vera.
    static func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
        for _ in 0..<5000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    static func pages(_ events: [ScanEvent]) -> [ScannedPage] {
        events.compactMap { if case let .page(p) = $0 { p } else { nil } }
    }

    static func messages(_ events: [ScanEvent]) -> [String] {
        events.compactMap { if case let .progress(_, m) = $0 { m } else { nil } }
    }

    static let adfConfig: FakeESCLServer.Config = {
        var config = FakeESCLServer.Config()
        config.capabilitiesXML = ESCLFixtures.hpOfficeJetWithADF
        config.statuses = [ESCLFixtures.idleAdfLoaded]
        return config
    }()

    static let feeder = ScanSettings(source: .feeder, resolution: 300)

    // MARK: Scoperta e capacità

    @Test("scoperta inoltrata dal browser; senza browser flusso chiuso")
    func scoperta() async {
        let server = FakeESCLServer()
        let engine = Self.engine(server, browser: FakeESCLBrowser(scripted: [.appeared(Self.device())]))
        var events: [DiscoveryEvent] = []
        for await event in engine.discoveryEvents() { events.append(event) }
        #expect(events == [.appeared(Self.device())])
        var count = 0
        for await _ in Self.engine(server).discoveryEvents() { count += 1 }
        #expect(count == 0)
        #expect(engine.kind == .escl)
    }

    @Test("capacità con cache per dispositivo, anche per la scansione successiva")
    func capacitaInCache() async throws {
        let server = FakeESCLServer(config: Self.adfConfig)
        let engine = Self.engine(server)
        let caps = try await engine.capabilities(of: Self.device())
        #expect(caps.sources == [.flatbed, .feeder])
        #expect(caps.flatbedPaperSizes == [.a4, .a5, .letter])
        _ = try await engine.capabilities(of: Self.device())
        let result = await Self.collect(engine.scan(Self.device(), settings: ScanSettings()))
        #expect(result.error == nil)
        #expect(await server.count(method: "GET", suffix: "/ScannerCapabilities") == 1)
    }

    @Test("dispositivo di un altro motore o non di rete")
    func dispositivoSbagliato() async {
        let engine = Self.engine(FakeESCLServer())
        var brother = Self.device()
        brother.protocolKind = .brother
        await #expect(throws: ScanError.noEngineAvailable) { try await engine.capabilities(of: brother) }
        let local = ScannerDevice(id: ScannerID("x"), name: "x", protocolKind: .escl, endpoint: .local(identifier: "x"))
        let result = await Self.collect(engine.scan(local, settings: ScanSettings()))
        #expect(result.error == .unsupportedSetting("il motore AirScan lavora solo con scanner di rete"))
    }

    // MARK: Piano

    @Test("piano: una pagina, DELETE del lavoro e nessun secondo NextDocument")
    func piano() async {
        var config = FakeESCLServer.Config()
        config.pages = [ESCLFixtures.jpeg(1), ESCLFixtures.jpeg(2)]
        let (events, error, server) = await Self.run(config, settings: ScanSettings(source: .flatbed, resolution: 250))
        #expect(error == nil)
        let pages = Self.pages(events)
        #expect(pages.count == 1)
        #expect(pages.first?.image == .encoded(ESCLFixtures.jpeg(1), .jpeg))
        #expect(pages.first?.resolution == 300)
        #expect(pages.first?.index == 0)
        #expect(events.last == .finished(pageCount: 1))
        #expect(await server.nextDocumentRequests == 1)
        #expect(await server.unwantedSecondScan == false)
        let job = await server.jobPaths.first
        #expect(await server.deleteRequests == [job].compactMap { $0 })
        #expect(await server.paths() == [
            "/eSCL/ScannerCapabilities", "/eSCL/ScannerStatus", "/eSCL/ScanJobs",
            "\(job ?? "")/NextDocument", job ?? "",
        ])
        let messages = Self.messages(events)
        #expect(messages.first == "Collegamento a HP ENVY 6000 series…")
        #expect(messages.contains("Acquisizione pagina 1…"))
    }

    @Test("piano: PNG e TIFF riconosciuti dai byte anche se Content-Type dice JPEG")
    func pianoPNG() async {
        for (data, type) in [(ESCLFixtures.png(3), EncodedImageType.png), (ESCLFixtures.tiff, .tiff)] {
            var config = FakeESCLServer.Config()
            config.pages = [data]
            let (events, error, _) = await Self.run(config)
            #expect(error == nil)
            #expect(Self.pages(events).first?.image == .encoded(data, type))
        }
    }

    @Test("piano: nessuna pagina → violazione di protocollo e DELETE")
    func pianoSenzaPagine() async {
        var config = FakeESCLServer.Config()
        config.pages = []
        config.statuses = [ESCLFixtures.idleAdfEmpty]
        let (_, error, server) = await Self.run(config)
        #expect(error == .protocolViolation("lo scanner non ha inviato pagine"))
        #expect(await server.deleteRequests.count == 1)
    }

    @Test("piano: PDF, corpo vuoto o errore HTTP su NextDocument → violazione e DELETE")
    func pianoRisposteSbagliate() async {
        var pdf = FakeESCLServer.Config()
        pdf.pages = [ESCLFixtures.pdf]
        var empty = FakeESCLServer.Config()
        empty.pages = [Data()]
        var http500 = FakeESCLServer.Config()
        http500.pages = []
        http500.nextDocumentStatusOverride = 500
        let cases: [(FakeESCLServer.Config, ScanError)] = [
            (pdf, .protocolViolation("lo scanner ha inviato un PDF invece di un'immagine")),
            (empty, .protocolViolation("lo scanner ha inviato una pagina vuota")),
            (http500, .protocolViolation("errore nello scaricare la pagina (HTTP 500)")),
        ]
        for (config, expected) in cases {
            let (events, error, server) = await Self.run(config)
            #expect(error == expected)
            #expect(Self.pages(events).isEmpty)
            #expect(await server.deleteRequests.count == 1)
        }
    }

    @Test("piano: pagina pronta dopo alcuni 503")
    func pianoConAttesa() async {
        var config = FakeESCLServer.Config()
        config.notReadyBeforePage = [0: 3]
        let sleeps = SleepRecorder()
        let (events, error, server) = await Self.run(config, sleeps: sleeps)
        #expect(error == nil)
        #expect(Self.pages(events).count == 1)
        #expect(await server.nextDocumentRequests == 4)
        // Senza Retry-After si usa l'attesa breve della politica.
        #expect(await sleeps.durations == [.seconds(1), .seconds(1), .seconds(1)])
        #expect(Self.messages(events).contains("Lo scanner sta ancora acquisendo la pagina 1…"))
    }

    @Test("NextDocument sempre 503 → tempo scaduto e DELETE")
    func pianoMaiPronto() async {
        var config = FakeESCLServer.Config()
        config.notReadyBeforePage = [0: 100]
        let (_, error, server) = await Self.run(config)
        #expect(error == .timeout)
        #expect(await server.nextDocumentRequests == Self.policy.nextDocumentAttempts)
        #expect(await server.deleteRequests.count == 1)
    }

    // MARK: Alimentatore

    @Test("alimentatore: tre pagine con 503 in mezzo, fine con 404")
    func alimentatoreTrePagine() async {
        var config = Self.adfConfig
        config.pages = [ESCLFixtures.jpeg(1), ESCLFixtures.jpeg(2), ESCLFixtures.jpeg(3)]
        config.notReadyBeforePage = [1: 2, 2: 1]
        let (events, error, server) = await Self.run(config, settings: Self.feeder)
        #expect(error == nil)
        let pages = Self.pages(events)
        #expect(pages.map(\.index) == [0, 1, 2])
        #expect(pages.map(\.image) == [1, 2, 3].map { PageImage.encoded(ESCLFixtures.jpeg($0), .jpeg) })
        #expect(events.last == .finished(pageCount: 3))
        #expect(await server.nextDocumentRequests == 3 + 3 + 1)
        #expect(await server.deleteRequests.isEmpty)
        let body = await server.postedBodies.first ?? ""
        #expect(body.contains("<pwg:InputSource>Feeder</pwg:InputSource>"))
        #expect(body.contains("<scan:Duplex>false</scan:Duplex>"))
    }

    @Test("alimentatore: fine con 410 Gone")
    func alimentatoreFine410() async {
        var config = Self.adfConfig
        config.pages = [ESCLFixtures.jpeg(1), ESCLFixtures.jpeg(2)]
        config.endStatus = 410
        let (events, error, _) = await Self.run(config, settings: Self.feeder)
        #expect(error == nil)
        #expect(events.last == .finished(pageCount: 2))
    }

    @Test("alimentatore vuoto, inceppato o aperto prima di cominciare: niente lavoro")
    func alimentatoreBloccato() async {
        let cases: [(String, ScanError)] = [
            (ESCLFixtures.idleAdfEmpty, .feederEmpty),
            (ESCLFixtures.adfJam, .paperJam),
            (ESCLFixtures.adfMispick, .paperJam),
            (ESCLFixtures.adfMultipick, .paperJam),
            (ESCLFixtures.adfDoorOpen, .coverOpen),
            (ESCLFixtures.adfHatchOpen, .coverOpen),
        ]
        for (status, expected) in cases {
            var config = Self.adfConfig
            config.statuses = [status]
            let (_, error, server) = await Self.run(config, settings: Self.feeder)
            #expect(error == expected)
            #expect(await server.count(method: "POST", suffix: "/ScanJobs") == 0)
        }
    }

    @Test("piano con alimentatore vuoto: si scansiona lo stesso")
    func pianoConAlimentatoreVuoto() async {
        var config = Self.adfConfig
        config.statuses = [ESCLFixtures.idleAdfEmpty]
        let (_, error, _) = await Self.run(config)
        #expect(error == nil)
    }

    @Test("alimentatore senza pagine: lo stato spiega perché")
    func alimentatoreSenzaPagine() async {
        let cases: [(String, ScanError)] = [
            (ESCLFixtures.idleAdfEmpty, .feederEmpty),
            (ESCLFixtures.adfJam, .paperJam),
            (ESCLFixtures.idleAdfLoaded, .protocolViolation("lo scanner non ha inviato pagine")),
        ]
        for (after, expected) in cases {
            var config = Self.adfConfig
            config.pages = []
            config.statuses = [ESCLFixtures.idleAdfLoaded, after]
            let (_, error, server) = await Self.run(config, settings: Self.feeder)
            #expect(error == expected)
            #expect(await server.deleteRequests.count == 1)
        }
    }

    @Test("alimentatore: errore dopo una pagina, la pagina resta e l'inceppamento è riconosciuto")
    func alimentatoreErroreDopoPagina() async {
        var config = Self.adfConfig
        config.pages = [ESCLFixtures.jpeg(1), ESCLFixtures.jpeg(2)]
        config.failure = (.nextDocument(2), .unreachable("connessione persa"))
        config.statuses = [ESCLFixtures.idleAdfLoaded, ESCLFixtures.adfJam]
        let (events, error, server) = await Self.run(config, settings: Self.feeder)
        #expect(Self.pages(events).count == 1)
        #expect(error == .paperJam)
        #expect(await server.deleteRequests.count == 1)

        // Stato normale: si rilancia l'errore originale.
        config.statuses = [ESCLFixtures.idleAdfLoaded]
        let second = await Self.run(config, settings: Self.feeder)
        #expect(Self.pages(second.events).count == 1)
        #expect(second.error == .unreachable("connessione persa"))
    }

    @Test("alimentatore richiesto su uno scanner che non lo ha")
    func alimentatoreAssente() async {
        let (_, error, server) = await Self.run(FakeESCLServer.Config(), settings: Self.feeder)
        #expect(error == .unsupportedSetting("questo scanner non ha l'alimentatore automatico dei fogli"))
        #expect(await server.count(method: "POST", suffix: "/ScanJobs") == 0)
    }

    // MARK: Stato prima della scansione

    @Test("scanner occupato poi libero: attende e prosegue")
    func occupatoPoiLibero() async {
        var config = FakeESCLServer.Config()
        config.statuses = [ESCLFixtures.testing, ESCLFixtures.processing, ESCLFixtures.idle]
        let sleeps = SleepRecorder()
        let (events, error, server) = await Self.run(config, sleeps: sleeps)
        #expect(error == nil)
        #expect(await sleeps.durations == [.seconds(2), .seconds(2)])
        #expect(await server.count(method: "GET", suffix: "/ScannerStatus") == 3)
        #expect(Self.messages(events).contains("Lo scanner è occupato, nuovo tentativo tra poco (2 di 3)…"))
    }

    @Test("scanner sempre occupato → occupato, senza creare il lavoro")
    func sempreOccupato() async {
        var config = FakeESCLServer.Config()
        config.statuses = [ESCLFixtures.processing]
        let (_, error, server) = await Self.run(config)
        #expect(error == .busy)
        #expect(await server.count(method: "GET", suffix: "/ScannerStatus") == Self.policy.busyStateAttempts)
        #expect(await server.count(method: "POST", suffix: "/ScanJobs") == 0)
    }

    @Test("Stopped, Down o stato illeggibile: si prova comunque")
    func statoNonBloccante() async {
        var stopped = FakeESCLServer.Config()
        stopped.statuses = [ESCLFixtures.stopped]
        var down = FakeESCLServer.Config()
        down.statuses = [ESCLFixtures.down]
        var missing = FakeESCLServer.Config()
        missing.statuses = []
        var broken = FakeESCLServer.Config()
        broken.statuses = ["<non xml"]
        var transportError = FakeESCLServer.Config()
        transportError.failure = (.status, .timeout)
        for config in [stopped, down, missing, broken, transportError] {
            let (events, error, _) = await Self.run(config)
            #expect(error == nil)
            #expect(Self.pages(events).count == 1)
        }
    }

    // MARK: Creazione del lavoro

    @Test("503 alla creazione: nuovi tentativi con attesa crescente")
    func creazioneOccupata() async {
        var config = FakeESCLServer.Config()
        config.createBusyCount = 2
        let sleeps = SleepRecorder()
        let (events, error, server) = await Self.run(config, sleeps: sleeps)
        #expect(error == nil)
        #expect(await sleeps.durations == [.seconds(1), .seconds(2)])
        #expect(await server.count(method: "POST", suffix: "/ScanJobs") == 3)
        #expect(Self.messages(events).contains("Lo scanner è occupato, nuovo tentativo (2 di 4)…"))
    }

    @Test("503 con Retry-After: rispettato con un tetto")
    func creazioneRetryAfter() async {
        var config = FakeESCLServer.Config()
        config.createBusyCount = 2
        config.createRetryAfter = "120"
        let sleeps = SleepRecorder()
        let (_, error, _) = await Self.run(config, sleeps: sleeps)
        #expect(error == nil)
        #expect(await sleeps.durations == [.seconds(10), .seconds(10)])

        config.createRetryAfter = "3"
        let short = SleepRecorder()
        _ = await Self.run(config, sleeps: short)
        #expect(await short.durations == [.seconds(3), .seconds(3)])
    }

    @Test("503 persistente alla creazione → occupato")
    func creazioneSempreOccupata() async {
        var config = FakeESCLServer.Config()
        config.createBusyCount = 100
        let (_, error, server) = await Self.run(config)
        #expect(error == .busy)
        #expect(await server.count(method: "POST", suffix: "/ScanJobs") == Self.policy.createJobAttempts)
    }

    @Test("409 o 400 alla prima richiesta: riprova una volta con la richiesta minima")
    func rifiutoPrimaRichiesta() async {
        for status in [409, 400] {
            var config = FakeESCLServer.Config()
            config.rejectStatus = status
            config.rejectCount = 1
            let (events, error, server) = await Self.run(config)
            #expect(error == nil)
            #expect(Self.pages(events).count == 1)
            let bodies = await server.postedBodies
            #expect(bodies.count == 2)
            #expect(bodies[0].contains("ScanRegion"))
            #expect(!bodies[1].contains("ScanRegion"))
            #expect(!bodies[1].contains("DocumentFormatExt"))
        }
    }

    @Test("409 anche con la richiesta minima → impostazione non supportata")
    func rifiutoPersistente() async {
        var config = FakeESCLServer.Config()
        config.rejectCount = 10
        let (_, error, server) = await Self.run(config)
        #expect(error == .unsupportedSetting("lo scanner ha rifiutato le impostazioni di scansione richieste (HTTP 409)"))
        #expect(await server.count(method: "POST", suffix: "/ScanJobs") == 2)
    }

    @Test("409 persistente dall'alimentatore che nel frattempo risulta vuoto → alimentatore vuoto")
    func rifiutoAlimentatoreVuoto() async {
        var config = Self.adfConfig
        config.rejectCount = 10
        config.statuses = [ESCLFixtures.idleAdfLoaded, ESCLFixtures.idleAdfEmpty]
        let (_, error, _) = await Self.run(config, settings: Self.feeder)
        #expect(error == .feederEmpty)
    }

    @Test("altro stato HTTP alla creazione → violazione di protocollo con il codice")
    func creazioneErroreServer() async {
        var config = FakeESCLServer.Config()
        config.createStatusOverride = 500
        let (_, error, _) = await Self.run(config)
        #expect(error == .protocolViolation("lo scanner ha rifiutato la richiesta di scansione (HTTP 500)"))
    }

    @Test("Location in ogni forma: si usa solo il percorso, host e porta restano quelli dello scanner")
    func formeLocation() async {
        let styles: [FakeESCLServer.LocationStyle] = [.relative, .bareID, .absolutePath, .absoluteOtherHost, .absoluteHTTPS, .localhost]
        for style in styles {
            var config = FakeESCLServer.Config()
            config.locationStyle = style
            let (events, error, server) = await Self.run(config)
            #expect(error == nil, "\(style)")
            #expect(Self.pages(events).count == 1, "\(style)")
            let requests = await server.requests
            #expect(requests.allSatisfy { $0.host == Self.host && $0.port == 80 && !$0.useTLS }, "\(style)")
            let job = await server.jobPaths.first ?? "?"
            #expect(requests.contains { $0.path == job + "/NextDocument" }, "\(style)")
        }
    }

    @Test("Location assente → violazione di protocollo")
    func locationAssente() async {
        var config = FakeESCLServer.Config()
        config.locationStyle = .missing
        let (_, error, server) = await Self.run(config)
        #expect(error == .protocolViolation("lo scanner ha accettato la scansione ma non ha indicato dove scaricarla (manca Location)"))
        #expect(await server.nextDocumentRequests == 0)
    }

    // MARK: Endpoint

    @Test("reindirizzamento su HTTPS: tutta la scansione passa in HTTPS")
    func scansioneHTTPS() async {
        var config = FakeESCLServer.Config()
        config.redirectToHTTPS = true
        let (events, error, server) = await Self.run(config)
        #expect(error == nil)
        #expect(Self.pages(events).count == 1)
        let requests = await server.requests
        #expect(requests.filter { !$0.useTLS }.count == 1)
        #expect(requests.filter(\.useTLS).allSatisfy { $0.port == 443 })
    }

    @Test("percorso rs non standard: ripiego su /eSCL per tutta la scansione")
    func scansionePercorsoRs() async {
        let (events, error, server) = await Self.run(FakeESCLServer.Config(), device: Self.device(rs: "/scanner/"))
        #expect(error == nil)
        #expect(Self.pages(events).count == 1)
        let paths = await server.paths()
        #expect(paths.first == "/scanner/ScannerCapabilities")
        #expect(paths.dropFirst().allSatisfy { $0.hasPrefix("/eSCL/") })
    }

    @Test("401 → irraggiungibile con spiegazione")
    func nonAutorizzato() async {
        var config = FakeESCLServer.Config()
        config.unauthorized = true
        let (_, error, _) = await Self.run(config)
        guard case let .unreachable(detail) = error else {
            Issue.record("errore inatteso \(String(describing: error))")
            return
        }
        #expect(detail.contains("HTTP 401"))
    }

    // MARK: Errori di trasporto

    @Test("errori di trasporto nei vari passi")
    func erroriTrasporto() async {
        var caps = FakeESCLServer.Config()
        caps.failure = (.capabilities, .unreachable("rete assente"))
        var create = FakeESCLServer.Config()
        create.failure = (.createJob, .timeout)
        var next = FakeESCLServer.Config()
        next.failure = (.nextDocument(1), .unreachable("connessione chiusa"))
        let cases: [(FakeESCLServer.Config, ScanError, Int)] = [
            (caps, .unreachable("rete assente"), 0),
            (create, .timeout, 0),
            (next, .unreachable("connessione chiusa"), 1),
        ]
        for (config, expected, deletes) in cases {
            let (_, error, server) = await Self.run(config)
            #expect(error == expected)
            #expect(await server.deleteRequests.count == deletes)
        }
    }

    @Test("DELETE fallito dopo la pagina del piano: la scansione riesce lo stesso")
    func deleteFallito() async {
        var config = FakeESCLServer.Config()
        config.failure = (.delete, .unreachable("chiusa"))
        let (events, error, _) = await Self.run(config)
        #expect(error == nil)
        #expect(events.last == .finished(pageCount: 1))
    }

    // MARK: Annullamento

    @Test("annullamento durante l'acquisizione: DELETE del lavoro")
    func annullamento() async throws {
        var config = FakeESCLServer.Config()
        config.hangOnNextDocument = true
        let server = FakeESCLServer(host: Self.host, config: config)
        let engine = ESCLScanEngine(transport: server, browser: nil, policy: Self.policy)
        let stream = engine.scan(Self.device(), settings: ScanSettings())
        let consumer = Task { await Self.collect(stream) }
        try await Self.waitUntil { await server.nextDocumentRequests > 0 }
        #expect(await server.nextDocumentRequests == 1)
        consumer.cancel()
        let result = await consumer.value
        #expect(Self.pages(result.events).isEmpty)
        #expect(result.error == nil || result.error == .cancelled)
        try await Self.waitUntil { await !server.deleteRequests.isEmpty }
        let job = await server.jobPaths.first
        #expect(await server.deleteRequests == [job].compactMap { $0 })
    }

    @Test("annullamento con scanAllPages: errore annullata")
    func annullamentoScanAllPages() async throws {
        var config = FakeESCLServer.Config()
        config.hangOnNextDocument = true
        let server = FakeESCLServer(host: Self.host, config: config)
        let engine = ESCLScanEngine(transport: server, browser: nil, policy: Self.policy)
        let task = Task { () -> ScanError? in
            do throws(ScanError) {
                _ = try await engine.scanAllPages(Self.device(), settings: ScanSettings())
                return nil
            } catch {
                return error
            }
        }
        try await Self.waitUntil { await server.nextDocumentRequests > 0 }
        task.cancel()
        let error = await task.value
        // Il flusso termina subito per il consumatore annullato; nessuna pagina arriva.
        #expect(error == nil || error == .cancelled)
        try await Self.waitUntil { await !server.deleteRequests.isEmpty }
        #expect(await server.deleteRequests.count == 1)
    }

    // MARK: Formati e diagnostica

    @Test("scanner solo PDF → impostazione non supportata, nessun lavoro")
    func soloPDF() async {
        var config = FakeESCLServer.Config()
        config.capabilitiesXML = ESCLFixtures.pdfOnly
        let (_, error, server) = await Self.run(config)
        #expect(error == .unsupportedSetting("lo scanner consegna solo PDF tramite AirScan, mentre servono immagini JPEG o PNG"))
        #expect(await server.count(method: "POST", suffix: "/ScanJobs") == 0)
    }

    @Test("Epson con prefissi diversi: chiede PNG e riceve PNG")
    func epsonPNG() async {
        var config = FakeESCLServer.Config()
        config.capabilitiesXML = ESCLFixtures.epsonPrefixesExtOnly
        config.pages = [ESCLFixtures.png(9)]
        let (events, error, server) = await Self.run(config)
        #expect(error == nil)
        #expect(Self.pages(events).first?.image == .encoded(ESCLFixtures.png(9), .png))
        #expect(await server.postedBodies.first?.contains("<pwg:DocumentFormat>image/png</pwg:DocumentFormat>") == true)
    }

    @Test("registro diagnostico: impostazioni, XML inviato, stati e tentativi")
    func registroDiagnostico() async throws {
        let session = DiagnosticSession()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("escl-diag-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = await session.start(fileURL: url)
        var config = FakeESCLServer.Config()
        config.createBusyCount = 1
        let server = FakeESCLServer(host: Self.host, config: config)
        let engine = Self.engine(server, diagnostics: session)
        let result = await Self.collect(engine.scan(Self.device(), settings: ScanSettings(colorMode: .grayscale, resolution: 150)))
        #expect(result.error == nil)
        let text = await log.text
        #expect(text.contains("eSCL: scansione su HP ENVY 6000 series"))
        #expect(text.contains("eSCL: impostazioni adattate: Platen, Grayscale8, 200 DPI"))
        #expect(text.contains("<scan:ScanSettings"))
        #expect(text.contains("503 alla creazione"))
        #expect(text.contains("eSCL: stato Idle") || text.contains("eSCL: stato idle"))
        // Il trasporto ha ricevuto il registro.
        #expect(text.contains(">> HTTP"))
    }
}

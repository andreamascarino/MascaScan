import Foundation

/// Documenti eSCL di prova. Non sono copie verbatim di dump: sono ricostruiti sul modello delle
/// risposte pubblicate nelle segnalazioni di sane-airscan, del backend escl di SANE e negli esempi
/// della specifica Mopria eSCL, con la struttura, i namespace e le stranezze tipiche di ogni famiglia
/// (elementi sconosciuti, profili multipli, prefissi diversi). La provenienza è annotata per ciascuno.
enum ESCLFixtures {
    // MARK: Capacità

    /// HP ENVY a getto d'inchiostro solo piano (famiglia ENVY 5000/6000/6400): firmware HP con
    /// `pwg:Version` 2.63, piano 2550×3508 (A4/Letter), DocumentFormat + DocumentFormatExt, PDF e JPEG,
    /// elementi HP aggiuntivi (`scan:ColorSpaces`, `scan:CcdChannels`, `scan:BinaryRendering`, `scan:eSCLConfigCap`).
    /// Ricostruito sul modello dei dump HP ENVY/DeskJet pubblicati nelle segnalazioni di sane-airscan.
    static let hpEnvyPlatenOnly = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:schemaLocation="http://schemas.hp.com/imaging/escl/2011/05/03 ../../schemas/eSCL.xsd">
    \t<pwg:Version>2.63</pwg:Version>
    \t<pwg:MakeAndModel>HP ENVY 6000 series</pwg:MakeAndModel>
    \t<pwg:SerialNumber>TH0A1B2C3D</pwg:SerialNumber>
    \t<scan:UUID>1c852a4d-b800-1f08-abcd-00110a1b2c3d</scan:UUID>
    \t<scan:AdminURI>http://HP00110A1B2C3D.local./#hId-pgDevInfo</scan:AdminURI>
    \t<scan:IconURI>http://HP00110A1B2C3D.local./ipp/images/printer.png</scan:IconURI>
    \t<scan:Platen>
    \t\t<scan:PlatenInputCaps>
    \t\t\t<scan:MinWidth>8</scan:MinWidth>
    \t\t\t<scan:MaxWidth>2550</scan:MaxWidth>
    \t\t\t<scan:MinHeight>8</scan:MinHeight>
    \t\t\t<scan:MaxHeight>3508</scan:MaxHeight>
    \t\t\t<scan:MaxPhysicalWidth>2550</scan:MaxPhysicalWidth>
    \t\t\t<scan:MaxPhysicalHeight>3508</scan:MaxPhysicalHeight>
    \t\t\t<scan:MaxScanRegions>1</scan:MaxScanRegions>
    \t\t\t<scan:SettingProfiles>
    \t\t\t\t<scan:SettingProfile>
    \t\t\t\t\t<scan:ColorModes>
    \t\t\t\t\t\t<scan:ColorMode>BlackAndWhite1</scan:ColorMode>
    \t\t\t\t\t\t<scan:ColorMode>Grayscale8</scan:ColorMode>
    \t\t\t\t\t\t<scan:ColorMode>RGB24</scan:ColorMode>
    \t\t\t\t\t</scan:ColorModes>
    \t\t\t\t\t<scan:ContentTypes>
    \t\t\t\t\t\t<pwg:ContentType>Photo</pwg:ContentType>
    \t\t\t\t\t\t<pwg:ContentType>Text</pwg:ContentType>
    \t\t\t\t\t\t<pwg:ContentType>TextAndPhoto</pwg:ContentType>
    \t\t\t\t\t</scan:ContentTypes>
    \t\t\t\t\t<scan:DocumentFormats>
    \t\t\t\t\t\t<pwg:DocumentFormat>application/pdf</pwg:DocumentFormat>
    \t\t\t\t\t\t<pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
    \t\t\t\t\t\t<scan:DocumentFormatExt>application/pdf</scan:DocumentFormatExt>
    \t\t\t\t\t\t<scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>
    \t\t\t\t\t</scan:DocumentFormats>
    \t\t\t\t\t<scan:SupportedResolutions>
    \t\t\t\t\t\t<scan:DiscreteResolutions>
    \t\t\t\t\t\t\t<scan:DiscreteResolution><scan:XResolution>75</scan:XResolution><scan:YResolution>75</scan:YResolution></scan:DiscreteResolution>
    \t\t\t\t\t\t\t<scan:DiscreteResolution><scan:XResolution>100</scan:XResolution><scan:YResolution>100</scan:YResolution></scan:DiscreteResolution>
    \t\t\t\t\t\t\t<scan:DiscreteResolution><scan:XResolution>200</scan:XResolution><scan:YResolution>200</scan:YResolution></scan:DiscreteResolution>
    \t\t\t\t\t\t\t<scan:DiscreteResolution><scan:XResolution>300</scan:XResolution><scan:YResolution>300</scan:YResolution></scan:DiscreteResolution>
    \t\t\t\t\t\t\t<scan:DiscreteResolution><scan:XResolution>600</scan:XResolution><scan:YResolution>600</scan:YResolution></scan:DiscreteResolution>
    \t\t\t\t\t\t\t<scan:DiscreteResolution><scan:XResolution>1200</scan:XResolution><scan:YResolution>1200</scan:YResolution></scan:DiscreteResolution>
    \t\t\t\t\t\t</scan:DiscreteResolutions>
    \t\t\t\t\t</scan:SupportedResolutions>
    \t\t\t\t\t<scan:ColorSpaces><scan:ColorSpace>sRGB</scan:ColorSpace></scan:ColorSpaces>
    \t\t\t\t\t<scan:CcdChannels><scan:CcdChannel>NTSC</scan:CcdChannel><scan:CcdChannel>GrayCcdEmulated</scan:CcdChannel></scan:CcdChannels>
    \t\t\t\t\t<scan:BinaryRenderings><scan:BinaryRendering>Threshold</scan:BinaryRendering></scan:BinaryRenderings>
    \t\t\t\t</scan:SettingProfile>
    \t\t\t</scan:SettingProfiles>
    \t\t\t<scan:SupportedIntents>
    \t\t\t\t<scan:Intent>Document</scan:Intent>
    \t\t\t\t<scan:Intent>Photo</scan:Intent>
    \t\t\t\t<scan:Intent>Preview</scan:Intent>
    \t\t\t\t<scan:Intent>TextAndGraphic</scan:Intent>
    \t\t\t</scan:SupportedIntents>
    \t\t\t<scan:MaxOpticalXResolution>1200</scan:MaxOpticalXResolution>
    \t\t\t<scan:MaxOpticalYResolution>1200</scan:MaxOpticalYResolution>
    \t\t\t<scan:RiskyLeftMargin>0</scan:RiskyLeftMargin>
    \t\t\t<scan:RiskyRightMargin>0</scan:RiskyRightMargin>
    \t\t\t<scan:RiskyTopMargin>0</scan:RiskyTopMargin>
    \t\t\t<scan:RiskyBottomMargin>0</scan:RiskyBottomMargin>
    \t\t</scan:PlatenInputCaps>
    \t</scan:Platen>
    \t<scan:eSCLConfigCap>
    \t\t<scan:StateSupport><scan:State>disabled</scan:State><scan:State>enabled</scan:State></scan:StateSupport>
    \t\t<scan:ScanToEmailSetupSupport>true</scan:ScanToEmailSetupSupport>
    \t</scan:eSCLConfigCap>
    \t<scan:BrightnessSupport><scan:Min>0</scan:Min><scan:Max>2000</scan:Max><scan:Normal>1000</scan:Normal><scan:Step>1</scan:Step></scan:BrightnessSupport>
    </scan:ScannerCapabilities>
    """

    /// HP ENVY Pro / OfficeJet con alimentatore (famiglia ENVY Pro 6400, OfficeJet Pro 8020/9010):
    /// piano A4/Letter, ADF fronte e fronte-retro fino a Legal (4200), risoluzioni dell'ADF ridotte
    /// (fino a 300), `scan:FeederCapacity`, `scan:AdfOptions`, profili multipli nel piano.
    /// Ricostruito sul modello dei dump HP OfficeJet pubblicati nelle segnalazioni di sane-airscan.
    static let hpOfficeJetWithADF = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
      <pwg:Version>2.62</pwg:Version>
      <pwg:MakeAndModel>HP ENVY Pro 6400 series</pwg:MakeAndModel>
      <pwg:SerialNumber>CN0B1C2D3E</pwg:SerialNumber>
      <scan:UUID>564e4333-4b30-3045-3133-a0b3cc0a1b2c</scan:UUID>
      <scan:Platen>
        <scan:PlatenInputCaps>
          <scan:MinWidth>8</scan:MinWidth>
          <scan:MaxWidth>2550</scan:MaxWidth>
          <scan:MinHeight>8</scan:MinHeight>
          <scan:MaxHeight>3508</scan:MaxHeight>
          <scan:MaxScanRegions>1</scan:MaxScanRegions>
          <scan:SettingProfiles>
            <scan:SettingProfile>
              <scan:ColorModes>
                <scan:ColorMode>Grayscale8</scan:ColorMode>
                <scan:ColorMode>RGB24</scan:ColorMode>
              </scan:ColorModes>
              <scan:DocumentFormats>
                <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
                <pwg:DocumentFormat>application/pdf</pwg:DocumentFormat>
                <scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>
                <scan:DocumentFormatExt>application/pdf</scan:DocumentFormatExt>
              </scan:DocumentFormats>
              <scan:SupportedResolutions>
                <scan:DiscreteResolutions>
                  <scan:DiscreteResolution><scan:XResolution>75</scan:XResolution><scan:YResolution>75</scan:YResolution></scan:DiscreteResolution>
                  <scan:DiscreteResolution><scan:XResolution>200</scan:XResolution><scan:YResolution>200</scan:YResolution></scan:DiscreteResolution>
                  <scan:DiscreteResolution><scan:XResolution>300</scan:XResolution><scan:YResolution>300</scan:YResolution></scan:DiscreteResolution>
                </scan:DiscreteResolutions>
              </scan:SupportedResolutions>
            </scan:SettingProfile>
            <scan:SettingProfile>
              <scan:ColorModes>
                <scan:ColorMode>RGB24</scan:ColorMode>
              </scan:ColorModes>
              <scan:DocumentFormats>
                <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
              </scan:DocumentFormats>
              <scan:SupportedResolutions>
                <scan:DiscreteResolutions>
                  <scan:DiscreteResolution><scan:XResolution>600</scan:XResolution><scan:YResolution>600</scan:YResolution></scan:DiscreteResolution>
                  <scan:DiscreteResolution><scan:XResolution>1200</scan:XResolution><scan:YResolution>1200</scan:YResolution></scan:DiscreteResolution>
                </scan:DiscreteResolutions>
              </scan:SupportedResolutions>
            </scan:SettingProfile>
          </scan:SettingProfiles>
          <scan:SupportedIntents><scan:Intent>Document</scan:Intent><scan:Intent>Photo</scan:Intent></scan:SupportedIntents>
        </scan:PlatenInputCaps>
      </scan:Platen>
      <scan:Adf>
        <scan:AdfSimplexInputCaps>
          <scan:MinWidth>1200</scan:MinWidth>
          <scan:MaxWidth>2550</scan:MaxWidth>
          <scan:MinHeight>1500</scan:MinHeight>
          <scan:MaxHeight>4200</scan:MaxHeight>
          <scan:SettingProfiles>
            <scan:SettingProfile>
              <scan:ColorModes>
                <scan:ColorMode>Grayscale8</scan:ColorMode>
                <scan:ColorMode>RGB24</scan:ColorMode>
              </scan:ColorModes>
              <scan:DocumentFormats>
                <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
                <pwg:DocumentFormat>application/pdf</pwg:DocumentFormat>
                <scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>
              </scan:DocumentFormats>
              <scan:SupportedResolutions>
                <scan:DiscreteResolutions>
                  <scan:DiscreteResolution><scan:XResolution>75</scan:XResolution><scan:YResolution>75</scan:YResolution></scan:DiscreteResolution>
                  <scan:DiscreteResolution><scan:XResolution>200</scan:XResolution><scan:YResolution>200</scan:YResolution></scan:DiscreteResolution>
                  <scan:DiscreteResolution><scan:XResolution>300</scan:XResolution><scan:YResolution>300</scan:YResolution></scan:DiscreteResolution>
                </scan:DiscreteResolutions>
              </scan:SupportedResolutions>
            </scan:SettingProfile>
          </scan:SettingProfiles>
        </scan:AdfSimplexInputCaps>
        <scan:AdfDuplexInputCaps>
          <scan:MinWidth>1200</scan:MinWidth>
          <scan:MaxWidth>2550</scan:MaxWidth>
          <scan:MinHeight>1500</scan:MinHeight>
          <scan:MaxHeight>3600</scan:MaxHeight>
          <scan:SettingProfiles>
            <scan:SettingProfile>
              <scan:ColorModes><scan:ColorMode>RGB24</scan:ColorMode></scan:ColorModes>
              <scan:DocumentFormats><pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat></scan:DocumentFormats>
              <scan:SupportedResolutions><scan:DiscreteResolutions>
                <scan:DiscreteResolution><scan:XResolution>200</scan:XResolution><scan:YResolution>200</scan:YResolution></scan:DiscreteResolution>
              </scan:DiscreteResolutions></scan:SupportedResolutions>
            </scan:SettingProfile>
          </scan:SettingProfiles>
        </scan:AdfDuplexInputCaps>
        <scan:FeederCapacity>35</scan:FeederCapacity>
        <scan:AdfOptions>
          <scan:AdfOption>DetectPaperLoaded</scan:AdfOption>
          <scan:AdfOption>SelectSinglePage</scan:AdfOption>
          <scan:AdfOption>Duplex</scan:AdfOption>
        </scan:AdfOptions>
      </scan:Adf>
    </scan:ScannerCapabilities>
    """

    /// Risoluzioni come intervallo (`scan:ResolutionRange` con `XResolutionRange`/`YResolutionRange`),
    /// tipico di Kyocera e di alcuni Xerox; versione 2.5. Ricostruito dalla struttura della specifica
    /// Mopria eSCL e dalle segnalazioni del backend escl di SANE.
    static let kyoceraRange = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
      <pwg:Version>2.5</pwg:Version>
      <pwg:MakeAndModel>Kyocera ECOSYS M2540dn</pwg:MakeAndModel>
      <scan:Platen>
        <scan:PlatenInputCaps>
          <scan:MinWidth>300</scan:MinWidth>
          <scan:MaxWidth>2551</scan:MaxWidth>
          <scan:MinHeight>300</scan:MinHeight>
          <scan:MaxHeight>4205</scan:MaxHeight>
          <scan:SettingProfiles>
            <scan:SettingProfile>
              <scan:ColorModes>
                <scan:ColorMode>BlackAndWhite1</scan:ColorMode>
                <scan:ColorMode>Grayscale8</scan:ColorMode>
                <scan:ColorMode>RGB24</scan:ColorMode>
              </scan:ColorModes>
              <scan:DocumentFormats>
                <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
                <pwg:DocumentFormat>application/pdf</pwg:DocumentFormat>
              </scan:DocumentFormats>
              <scan:SupportedResolutions>
                <scan:ResolutionRange>
                  <scan:XResolutionRange><scan:Min>100</scan:Min><scan:Max>600</scan:Max><scan:Normal>300</scan:Normal><scan:Step>100</scan:Step></scan:XResolutionRange>
                  <scan:YResolutionRange><scan:Min>100</scan:Min><scan:Max>600</scan:Max><scan:Normal>300</scan:Normal><scan:Step>100</scan:Step></scan:YResolutionRange>
                </scan:ResolutionRange>
              </scan:SupportedResolutions>
            </scan:SettingProfile>
          </scan:SettingProfiles>
        </scan:PlatenInputCaps>
      </scan:Platen>
    </scan:ScannerCapabilities>
    """

    /// Prefissi diversi: namespace predefinito per `scan`, prefisso `p` per pwg, e solo `DocumentFormatExt`
    /// (nessun `pwg:DocumentFormat`), con PNG e senza JPEG. Ricostruito sullo stile di alcuni server
    /// eSCL non HP (Epson, AirSane) segnalati nei progetti sane-airscan e AirSane.
    static let epsonPrefixesExtOnly = """
    <?xml version="1.0" encoding="UTF-8"?>
    <ScannerCapabilities xmlns="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:p="http://www.pwg.org/schemas/2010/12/sm">
      <p:Version>2.6</p:Version>
      <p:MakeAndModel>EPSON ET-2810 Series</p:MakeAndModel>
      <UUID>cfe92100-67c4-11d4-a45f-e0bb9e0a1b2c</UUID>
      <Platen>
        <PlatenInputCaps>
          <MinWidth>16</MinWidth>
          <MaxWidth>2550</MaxWidth>
          <MinHeight>16</MinHeight>
          <MaxHeight>3507</MaxHeight>
          <SettingProfiles>
            <SettingProfile>
              <ColorModes>
                <ColorMode>Grayscale8</ColorMode>
                <ColorMode>RGB24</ColorMode>
              </ColorModes>
              <DocumentFormats>
                <DocumentFormatExt>image/png</DocumentFormatExt>
                <DocumentFormatExt>application/pdf</DocumentFormatExt>
              </DocumentFormats>
              <SupportedResolutions>
                <DiscreteResolutions>
                  <DiscreteResolution><XResolution>100</XResolution><YResolution>100</YResolution></DiscreteResolution>
                  <DiscreteResolution><XResolution>300</XResolution><YResolution>300</YResolution></DiscreteResolution>
                  <DiscreteResolution><XResolution>600</XResolution><YResolution>600</YResolution></DiscreteResolution>
                </DiscreteResolutions>
              </SupportedResolutions>
            </SettingProfile>
          </SettingProfiles>
        </PlatenInputCaps>
      </Platen>
    </ScannerCapabilities>
    """

    /// Canon PIXMA (famiglia G/TS): piano 2550×3507, solo RGB24 e Grayscale8, JPEG e PDF, 75–600 DPI.
    /// Ricostruito sul modello dei dump Canon pubblicati nelle segnalazioni di sane-airscan.
    static let canonPixma = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm" xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03">
    <pwg:Version>2.5</pwg:Version>
    <pwg:MakeAndModel>Canon G3010 series</pwg:MakeAndModel>
    <pwg:SerialNumber>ABCD12345</pwg:SerialNumber>
    <scan:UUID>00000000-0000-1000-8000-00bbc1a2b3c4</scan:UUID>
    <scan:Platen><scan:PlatenInputCaps><scan:MinWidth>16</scan:MinWidth><scan:MaxWidth>2550</scan:MaxWidth><scan:MinHeight>16</scan:MinHeight><scan:MaxHeight>3507</scan:MaxHeight><scan:MaxScanRegions>1</scan:MaxScanRegions><scan:SettingProfiles><scan:SettingProfile><scan:ColorModes><scan:ColorMode>RGB24</scan:ColorMode><scan:ColorMode>Grayscale8</scan:ColorMode></scan:ColorModes><scan:DocumentFormats><pwg:DocumentFormat>application/pdf</pwg:DocumentFormat><pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat></scan:DocumentFormats><scan:SupportedResolutions><scan:DiscreteResolutions><scan:DiscreteResolution><scan:XResolution>75</scan:XResolution><scan:YResolution>75</scan:YResolution></scan:DiscreteResolution><scan:DiscreteResolution><scan:XResolution>150</scan:XResolution><scan:YResolution>150</scan:YResolution></scan:DiscreteResolution><scan:DiscreteResolution><scan:XResolution>300</scan:XResolution><scan:YResolution>300</scan:YResolution></scan:DiscreteResolution><scan:DiscreteResolution><scan:XResolution>600</scan:XResolution><scan:YResolution>600</scan:YResolution></scan:DiscreteResolution></scan:DiscreteResolutions></scan:SupportedResolutions></scan:SettingProfile></scan:SettingProfiles></scan:PlatenInputCaps></scan:Platen>
    </scan:ScannerCapabilities>
    """

    /// Scanner (fittizio) che consegna solo PDF: deve far scattare il ripiego su un altro motore.
    static let pdfOnly = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
      <pwg:Version>2.0</pwg:Version>
      <pwg:MakeAndModel>Scanner solo PDF</pwg:MakeAndModel>
      <scan:Platen><scan:PlatenInputCaps>
        <scan:MaxWidth>2550</scan:MaxWidth><scan:MaxHeight>3300</scan:MaxHeight>
        <scan:SettingProfiles><scan:SettingProfile>
          <scan:ColorModes><scan:ColorMode>RGB24</scan:ColorMode></scan:ColorModes>
          <scan:DocumentFormats><pwg:DocumentFormat>application/pdf</pwg:DocumentFormat></scan:DocumentFormats>
          <scan:SupportedResolutions><scan:DiscreteResolutions><scan:DiscreteResolution><scan:XResolution>300</scan:XResolution><scan:YResolution>300</scan:YResolution></scan:DiscreteResolution></scan:DiscreteResolutions></scan:SupportedResolutions>
        </scan:SettingProfile></scan:SettingProfiles>
      </scan:PlatenInputCaps></scan:Platen>
    </scan:ScannerCapabilities>
    """

    /// Documento minimo con campi mancanti: niente versione, niente misure, niente formati.
    static let sparse = """
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
      <scan:Platen><scan:PlatenInputCaps>
        <scan:SettingProfiles><scan:SettingProfile>
          <scan:ColorModes><scan:ColorMode>RGB24</scan:ColorMode><scan:ColorMode>FancyMode</scan:ColorMode></scan:ColorModes>
        </scan:SettingProfile></scan:SettingProfiles>
      </scan:PlatenInputCaps></scan:Platen>
      <scan:Sconosciuto><scan:Altro>x</scan:Altro></scan:Sconosciuto>
    </scan:ScannerCapabilities>
    """

    // MARK: Stato

    /// `ScannerStatus` nello stile HP, con un lavoro concluso nell'elenco.
    static func status(state: String = "Idle", adf: String? = nil, jobs: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <scan:ScannerStatus xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
        \t<pwg:Version>2.63</pwg:Version>
        \t<pwg:State>\(state)</pwg:State>
        \(adf.map { "\t<scan:AdfState>\($0)</scan:AdfState>" } ?? "")
        \t<scan:Jobs>\(jobs)</scan:Jobs>
        </scan:ScannerStatus>
        """
    }

    static let completedJob = """
    <scan:JobInfo>
    \t<pwg:JobUri>/eSCL/ScanJobs/7f1e2d3c-0001-1000-8000-00110a1b2c3d</pwg:JobUri>
    \t<pwg:JobUuid>7f1e2d3c-0001-1000-8000-00110a1b2c3d</pwg:JobUuid>
    \t<scan:Age>42</scan:Age>
    \t<pwg:ImagesCompleted>2</pwg:ImagesCompleted>
    \t<pwg:ImagesToTransfer>0</pwg:ImagesToTransfer>
    \t<pwg:JobState>Completed</pwg:JobState>
    \t<pwg:JobStateReasons><pwg:JobStateReason>JobCompletedSuccessfully</pwg:JobStateReason></pwg:JobStateReasons>
    </scan:JobInfo>
    <scan:JobInfo>
    \t<pwg:JobUri>/eSCL/ScanJobs/7f1e2d3c-0002-1000-8000-00110a1b2c3d</pwg:JobUri>
    \t<pwg:JobUuid>7f1e2d3c-0002-1000-8000-00110a1b2c3d</pwg:JobUuid>
    \t<pwg:ImagesCompleted>0</pwg:ImagesCompleted>
    \t<pwg:ImagesToTransfer>1</pwg:ImagesToTransfer>
    \t<pwg:JobState>Processing</pwg:JobState>
    \t<pwg:JobStateReasons><pwg:JobStateReason>JobScanning</pwg:JobStateReason></pwg:JobStateReasons>
    </scan:JobInfo>
    """

    static let idle = status()
    static let idleAdfEmpty = status(adf: "ScannerAdfEmpty")
    static let idleAdfLoaded = status(adf: "ScannerAdfLoaded")
    static let processing = status(state: "Processing")
    static let testing = status(state: "Testing")
    static let stopped = status(state: "Stopped")
    static let down = status(state: "Down")
    static let adfJam = status(state: "Stopped", adf: "ScannerAdfJam")
    static let adfDoorOpen = status(state: "Stopped", adf: "ScannerAdfDoorOpen")
    static let adfHatchOpen = status(state: "Stopped", adf: "ScannerAdfHatchOpen")
    static let adfMispick = status(adf: "ScannerAdfMispick")
    static let adfMultipick = status(adf: "ScannerAdfMultipickDetected")
    static let withJobs = status(state: "Processing", adf: "ScannerAdfProcessing", jobs: completedJob)

    // MARK: Immagini finte

    /// JPEG finto: marcatore SOI e qualche byte; basta al riconoscimento dai byte iniziali.
    static func jpeg(_ seed: UInt8) -> Data { Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, seed, seed &+ 1, 0xFF, 0xD9]) }
    static func png(_ seed: UInt8) -> Data { Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, seed]) }
    static let tiff = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00])
    static let pdf = Data("%PDF-1.4\n%fine".utf8)
}

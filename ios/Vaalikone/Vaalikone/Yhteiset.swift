import SwiftUI
import VaalikoneData

extension Color {
    /// Jaa ja ei ovat tarkoituksella sininen ja oranssi: vihreä ja punainen näyttäisivät arvioilta.
    static let jaa = Color(vaalea: 0x2A78D6, tumma: 0x3987E5)
    static let ei = Color(vaalea: 0xEB6834, tumma: 0xD95926)

    init(vaalea: UInt32, tumma: UInt32) {
        self.init(uiColor: UIColor { piirteet in
            let v = piirteet.userInterfaceStyle == .dark ? tumma : vaalea
            return UIColor(red: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255,
                           blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }
}

extension Osuus {
    /// Kokonaisina prosentteina, mutta 0 % ja 100 % vain kun ne pitävät tarkasti paikkansa.
    var prosentti: String {
        let pyoristyyRajalle = osumat > 0 && osumat < kaikki && (arvo < 0.005 || arvo >= 0.995)
        let rajattu = pyoristyyRajalle ? min(max(arvo, 0.001), 0.999) : arvo
        return rajattu.formatted(.percent.precision(.fractionLength(pyoristyyRajalle ? 1 : 0)).locale(.suomi))
    }
    var luvut: String { "\(osumat.ryhmitelty) / \(kaikki.ryhmitelty)" }
}

extension Int {
    var ryhmitelty: String { formatted(.number.locale(.suomi)) }
}

extension Locale {
    static let suomi = Locale(identifier: "fi_FI")
}

/// Teksti, jossa osumat on lihavoitu ja taustavärjätty.
func korostettu(_ palat: [Pala]) -> AttributedString {
    palat.reduce(into: AttributedString()) { tulos, pala in
        var osa = AttributedString(pala.teksti)
        if pala.osuma { osa.korosta() }
        tulos += osa
    }
}

func korostettu(_ teksti: String, termit: [String]) -> AttributedString {
    var tulos = AttributedString()
    var kohta = teksti.startIndex
    for osuma in Hakusanat.osumat(teksti, termit: termit) {
        tulos += AttributedString(teksti[kohta..<osuma.lowerBound])
        var osa = AttributedString(teksti[osuma])
        osa.korosta()
        tulos += osa
        kohta = osuma.upperBound
    }
    return tulos + AttributedString(teksti[kohta...])
}

private extension AttributedString {
    mutating func korosta() {
        self.inlinePresentationIntent = .stronglyEmphasized
        self.backgroundColor = .yellow.opacity(0.35)
    }
}

/// Lataa arvon aina, kun avain vaihtuu. Vanha tulos jää näkyviin, kunnes uusi on valmis.
struct Lataus<Avain: Equatable & Sendable, Tulos: Sendable, Sisalto: View>: View {
    @Environment(\.kanta) private var kanta
    let avain: Avain
    /// Kirjoitettaessa odotetaan hetki, ettei jokaisesta kirjaimesta tule omaa hakua.
    var viive: Duration = .zero
    let hae: @Sendable (Kanta, Avain) async throws -> Tulos
    @ViewBuilder let sisalto: (Tulos) -> Sisalto

    @State private var tulos: Result<Tulos, any Error>?

    var body: some View {
        Group {
            switch tulos {
            case .success(let arvo): sisalto(arvo)
            case .failure(let virhe):
                Label(virhe.localizedDescription, systemImage: "exclamationmark.triangle")
            case nil:
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task(id: avain) {
            guard let kanta else { return }
            do {
                if tulos != nil { try await Task.sleep(for: viive) }
                let arvo = try await hae(kanta, avain)
                try Task.checkCancellation()
                tulos = .success(arvo)
            } catch is CancellationError {
            } catch {
                tulos = .failure(error)
            }
        }
    }
}

struct DokumenttiRivi: View {
    let dokumentti: Dokumentti
    var kohta: [Pala] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tiedot).font(.caption).foregroundStyle(.secondary)
            Text(dokumentti.otsikko).font(.subheadline.weight(.semibold)).lineLimit(4)
            if !kohta.isEmpty {
                Text(korostettu(kohta)).font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tiedot: String {
        [dokumentti.puolue, dokumentti.tyypinNimi, dokumentti.vuosi.map(String.init)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct AanestysRivi<Lisa: View>: View {
    let aanestys: Aanestys
    @ViewBuilder var lisa: Lisa

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([aanestys.paiva, aanestys.asiakirja].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            Text(aanestys.otsikko).font(.subheadline.weight(.semibold)).lineLimit(5)
            Text(aanestys.asia).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            lisa
        }
        .accessibilityElement(children: .combine)
    }
}

/// Nimi, lukumäärät ja prosentti: rinnakkain, suurella tekstillä allekkain.
struct Lukurivi: View {
    let nimi: String
    let osuus: Osuus
    var korosta = false
    @Environment(\.dynamicTypeSize) private var tekstikoko

    var body: some View {
        let suuri = tekstikoko.isAccessibilitySize
        let asettelu = suuri ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        asettelu {
            Text(nimi).fontWeight(korosta ? .semibold : nil)
            if !suuri { Spacer() }
            Text(osuus.luvut).font(.footnote).foregroundStyle(.secondary)
            Text(osuus.prosentti).fontWeight(.semibold)
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Jaa- ja ei-äänet palkkina ja aina myös lukuina.
struct Aanipalkki: View {
    let nimi: String?
    let aanet: Aanimaarat
    @ScaledMetric private var korkeus = 8.0
    @Environment(\.dynamicTypeSize) private var tekstikoko

    init(_ aanet: Aanimaarat, nimi: String? = nil) {
        self.aanet = aanet
        self.nimi = nimi
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if tekstikoko.isAccessibilitySize, let nimi {
                Text(nimi).font(.footnote.weight(.semibold))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !tekstikoko.isAccessibilitySize {
                    if let nimi { Text(nimi).fontWeight(.semibold) }
                    Spacer(minLength: 0)
                }
                Text("Jaa \(aanet.jaa)").monospacedDigit()
                Text("Ei \(aanet.ei)").monospacedDigit()
            }
            .font(.footnote)
            GeometryReader { tila in
                let summa = aanet.jaa + aanet.ei
                HStack(spacing: aanet.jaa > 0 && aanet.ei > 0 ? 2 : 0) {
                    if summa == 0 {
                        Rectangle().fill(.quaternary)
                    } else {
                        Rectangle().fill(Color.jaa)
                            .frame(width: max(0, tila.size.width - 2) * Double(aanet.jaa) / Double(summa))
                        if aanet.ei > 0 { Rectangle().fill(Color.ei) }
                    }
                }
                .clipShape(.rect(cornerRadius: 3))
            }
            .frame(height: korkeus)
            .accessibilityHidden(true)
        }
        // VoiceOver lukee ryhmän ja äänet yhtenä kohtana
        .accessibilityElement(children: .combine)
    }
}

struct Osuuspalkki: View {
    let osuus: Double
    /// Palkin täysi pituus vastaa tätä osuutta.
    var enintaan = 1.0
    @ScaledMetric private var korkeus = 8.0

    var body: some View {
        GeometryReader { tila in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Color.jaa)
                    .frame(width: enintaan > 0 ? tila.size.width * min(1, osuus / enintaan) : 0)
            }
        }
        .frame(height: korkeus)
        .accessibilityHidden(true)
    }
}

/// Lyhyt selitys siitä, miten näkymän luvut on laskettu.
struct Laskutapa: View {
    var otsikko = "Näin luku on laskettu"
    let teksti: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(otsikko, systemImage: "function").font(.footnote.weight(.semibold))
            Text(teksti).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Näytä lisää", kun osumia on enemmän kuin ladattu.
struct LisaaPainike: View {
    let naytetty: Int
    let yhteensa: Int
    @Binding var raja: Int

    var body: some View {
        if naytetty < yhteensa {
            Button("Näytä lisää (\((yhteensa - naytetty).ryhmitelty) jäljellä)") { raja += 50 }
        }
    }
}

struct AineistonPaiva: View {
    @Environment(\.kanta) private var kanta

    var body: some View {
        if let t = kanta?.tiedot {
            Text("Aineisto: äänestykset \(t.viimeisinAanestys) asti. Sovellus ei anna äänestyssuositusta.")
        }
    }
}

/// Tietoja-painike jokaisen välilehden yläreunaan.
struct TietojaPainike: ViewModifier {
    @State private var auki = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tietoja", systemImage: "info.circle") { auki = true }
                }
            }
            .sheet(isPresented: $auki) { TietojaNakyma() }
    }
}

extension View {
    func tietojaPainike() -> some View { modifier(TietojaPainike()) }

    /// Kaikkien välilehtien yhteiset kohdenäkymät.
    func kohteet() -> some View {
        navigationDestination(for: Dokumenttikohde.self) { DokumenttiNakyma(kohde: $0) }
            .navigationDestination(for: Aanestys.self) { AanestysNakyma(aanestys: $0) }
    }
}

/// Äänestyksen tulossivu eduskunnan sivustolla. Jos sivu avaisi väärän äänestyksen, vain numero.
struct Eduskuntalinkki: View {
    let aanestys: Aanestys

    var body: some View {
        if let lahde = aanestys.lahde {
            Link(destination: lahde) { Label("Avaa eduskunnan tulossivu", systemImage: "arrow.up.right.square") }
        } else {
            LabeledContent("Eduskunnan äänestysnumero", value: aanestys.istuntonumero)
        }
    }
}

struct Dokumenttikohde: Hashable {
    let dokumentti: Dokumentti
    var termit: [String] = []
}

struct TietojaNakyma: View {
    @Environment(\.kanta) private var kanta
    @Environment(\.dismiss) private var sulje

    /// Numerot tulevat tiedostosta Versio.xcconfig.
    private static var versio: String {
        let tiedot = Bundle.main.infoDictionary
        return "\(tiedot?["CFBundleShortVersionString"] as? String ?? "–") (\(tiedot?["CFBundleVersion"] as? String ?? "–"))"
    }

    /// Inetorin yhteinen palautelomake, sama kuin muissa Inetorin sovelluksissa.
    private static let palaute = URL(string: "https://inetor.fi/feedback/")!.appending(queryItems: [
        URLQueryItem(name: "app", value: "vaalikone"),
        URLQueryItem(name: "v", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""),
        URLQueryItem(name: "p", value: "ios"),
        URLQueryItem(name: "lang", value: "fi"),
    ])

    var body: some View {
        NavigationStack {
            List {
                Section("Mikä tämä on") {
                    Text("Louhi Vaalikoneella voit louhia suomalaista poliittista aineistoa: puolueiden ohjelmia, vaihtoehtobudjetteja, ryhmäpuheenvuoroja ja eduskunnan äänestyksiä.")
                    Text("Sovellus ei anna äänestyssuositusta eikä arvioi puolueita. Se näyttää lähteet ja laskelmia niistä. Tulkinta jää sinulle.")
                        .fontWeight(.semibold)
                    Text("Tämä ei ole eduskunnan, minkään viranomaisen eikä puolueen sovellus. Äänestystiedot ovat eduskunnan avoimesta datasta ja ohjelmat puolueiden julkaisemista asiakirjoista.")
                    Link("Eduskunnan avoin data", destination: URL(string: "https://avoindata.eduskunta.fi/")!)
                }
                if let t = kanta?.tiedot {
                    Section("Aineisto") {
                        LabeledContent("Äänestykset asti", value: t.viimeisinAanestys)
                        LabeledContent("Aineisto koottu", value: t.luotu)
                        LabeledContent("Dokumentteja", value: t.dokumentteja.ryhmitelty)
                        LabeledContent("Äänestyksiä", value: t.aanestyksia.ryhmitelty)
                    }
                }
                Section("Tarkistettavuus") {
                    Text("Dokumenteista on linkki alkuperäiseen lähteeseen ja äänestyksistä eduskunnan tulossivulle, joten voit tarkistaa itse, mihin tieto perustuu. Noin joka kymmenennestä äänestyksestä näkyy vain asiakirjan tunnus ja äänestysnumero, koska eduskunnan sivu avaisi niistä väärän äänestyksen.")
                }
                Section("Rajoitukset") {
                    Text("Aineisto ei ole täydellinen. Kun puolueelta ei löydy osumaa, se ei tarkoita, ettei puolueella ole kantaa.")
                    Text("Haku etsii sanojen alkuja, joten yhdyssanan jälkiosa ei osu: ”voima” ei löydä sanaa ”ydinvoima”. PDF-tiedostoista luetuissa teksteissä tavutetut sanat voivat jäädä löytymättä.")
                }
                Section("Tietosuoja") {
                    Text("Haut ja laskelmat tehdään puhelimessa. Sovellus hakee kyselyjen väitteet Inetorin palvelimelta, mutta vastauksesi ja tuloksesi eivät lähde puhelimesta. Vastaukset tallennetaan puhelimeen, eivätkä ne tule varmuuskopioon. Lähdelinkit avautuvat selaimeen.")
                    Link("Tietosuojaseloste", destination: URL(string: "https://inetor.fi/vaalikone/privacy.html")!)
                }
                Section {
                    Link(destination: Self.palaute) { Label("Anna palautetta", systemImage: "bubble.left.and.text.bubble.right") }
                } footer: {
                    Text("Avaa Inetorin palautelomakkeen selaimeen. Osoitteessa on vain sovelluksen nimi ja versio, alusta ja kieli.")
                }
                Section {
                    LabeledContent("Versio", value: Self.versio)
                    LabeledContent("Tekijä", value: "Tero Rönkkö")
                    LabeledContent("Julkaisija", value: "Inetor Oy")
                }
            }
            .navigationTitle("Tietoja")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Valmis") { sulje() } }
        }
    }
}

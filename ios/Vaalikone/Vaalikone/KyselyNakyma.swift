import SwiftUI
import VaalikoneData

/// Kysely ja vastaukset. Vastaukset ovat vain muistissa: niitä ei tallenneta eikä lähetetä.
@MainActor @Observable
private final class KyselyMalli {
    private(set) var kysely: Puoluekysely?
    private(set) var alkupera = Kyselylahde.Alkupera.palvelin
    private(set) var virhe: String?
    var vastaukset: [Int: Vastaus] = [:]
    var nyt = 0

    @ObservationIgnored private let lahde = Kyselylahde(
        osoite: Kaynnistys.arvo("palvelin").flatMap(URL.init(string:)) ?? Kyselylahde.palvelin)

    /// Kysely ei vaihdu, kun vastaaminen on kesken tai tulos on näkyvissä.
    func paivita() async {
        guard vastaukset.isEmpty else { return }
        do {
            let (uusi, mista) = try await lahde.hae()
            guard vastaukset.isEmpty, !Task.isCancelled else { return }
            if uusi != kysely { nyt = 0 }
            (kysely, alkupera) = (uusi, mista)
            esitayta()
        } catch {
            virhe = error.localizedDescription
        }
    }

    func alusta() {
        vastaukset = [:]
        nyt = 0
    }

    /// Simulaattorikokeiluun: `-vastaa 20` vastaa 20 ensimmäiseen väitteeseen "samaa mieltä", loput ohitetaan.
    private func esitayta() {
        guard let maara = Kaynnistys.arvo("vastaa").flatMap(Int.init), let kohdat = kysely?.kohdat else { return }
        vastaukset = Dictionary(uniqueKeysWithValues: kohdat.enumerated().map { ($1.id, $0 < maara ? .samaa : .ohitettu) })
        nyt = kohdat.count
    }
}

/// Väitteet yksi kerrallaan ja lopuksi tulos.
struct KyselyNakyma: View {
    @State private var malli = KyselyMalli()

    var body: some View {
        NavigationStack {
            Group {
                if let kysely = malli.kysely {
                    if malli.nyt < kysely.kohdat.count {
                        let kohta = kysely.kohdat[malli.nyt]
                        VaiteNakyma(kysely: kysely, alkupera: malli.alkupera, kohta: kohta, numero: malli.nyt + 1,
                                    aiempi: malli.vastaukset[kohta.id],
                                    vastaa: { malli.vastaukset[kohta.id] = $0; malli.nyt += 1 },
                                    edellinen: { malli.nyt -= 1 })
                            .id(malli.nyt)
                    } else {
                        KyselytulosNakyma(kysely: kysely, alkupera: malli.alkupera, vastaukset: malli.vastaukset,
                                          nyt: $malli.nyt) {
                            malli.alusta()
                            Task { await malli.paivita() }
                        }
                    }
                } else if let virhe = malli.virhe {
                    ContentUnavailableView("Kyselyä ei voi avata", systemImage: "exclamationmark.triangle",
                                           description: Text(virhe))
                } else {
                    ProgressView("Haetaan kyselyä")
                }
            }
            .navigationTitle(malli.kysely?.nimi ?? "Kysely")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Puoluekohde.self) { PerusteluNakyma(kohde: $0) }
            .kohteet()
            .tietojaPainike()
        }
        // Pinossa eikä sisällössä: sisällön vaihtuminen käynnistäisi haun uudelleen
        .task { await malli.paivita() }
    }
}

/// Luonnosmerkintä, päivitysaika ja se, saatiinko kysely palvelimelta.
private struct KyselynTiedot: View {
    let kysely: Puoluekysely
    let alkupera: Kyselylahde.Alkupera

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if kysely.luonnos {
                Label("Luonnos: väitteiden sanamuotoja ei ole vielä tarkistettu.", systemImage: "pencil.and.outline")
            }
            Text("Päivitetty \(Paivays.suomeksi(kysely.paivitetty) ?? kysely.paivitetty)")
            if alkupera != .palvelin {
                Label("Uusinta kyselyä ei saatu haettua. Tämä on \(alkupera == .valimuisti ? "viimeksi haettu" : "sovelluksen mukana tullut") versio.",
                      systemImage: "wifi.slash")
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}

private struct VaiteNakyma: View {
    let kysely: Puoluekysely
    let alkupera: Kyselylahde.Alkupera
    let kohta: Kyselykohta
    let numero: Int
    /// Näkyy, kun väitteeseen palataan.
    let aiempi: Vastaus?
    let vastaa: (Vastaus) -> Void
    let edellinen: () -> Void
    @Environment(\.dynamicTypeSize) private var tekstikoko
    @Environment(\.verticalSizeClass) private var korkeus

    var body: some View {
        // Suurella tekstillä ja vaaka-asennossa painikkeet peittäisivät väitteen, joten ne tulevat sen perään
        let perassa = tekstikoko.isAccessibilitySize || korkeus == .compact
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                KyselynTiedot(kysely: kysely, alkupera: alkupera)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Väite \(numero) / \(kysely.kohdat.count)").font(.subheadline).monospacedDigit()
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(numero - 1), total: Double(kysely.kohdat.count)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(kohta.aihe).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Text(kohta.teksti).font(.title2.bold())
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                if perassa { painikkeet }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            if !perassa { painikkeet.padding().background(.bar) }
        }
    }

    private var painikkeet: some View {
        VStack(spacing: 10) {
            vastaus("Samaa mieltä", .samaa)
            vastaus("Eri mieltä", .eri)
            HStack {
                Button("Edellinen", systemImage: "chevron.left", action: edellinen).disabled(numero == 1)
                Spacer()
                Button("Ohita") { vastaa(.ohitettu) }
            }
            .padding(.top, 4)
            .frame(minHeight: 44)
        }
    }

    private func vastaus(_ nimi: String, _ arvo: Vastaus) -> some View {
        Button { vastaa(arvo) } label: {
            HStack {
                Text(nimi).fontWeight(.semibold)
                if aiempi == arvo { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityAddTraits(aiempi == arvo ? .isSelected : [])
    }
}

struct Puoluekohde: Hashable {
    let tulos: Kyselytulos
    let kohdat: [Kyselykohta]
    let vastaukset: [Int: Vastaus]
}

private struct KyselytulosNakyma: View {
    let kysely: Puoluekysely
    let alkupera: Kyselylahde.Alkupera
    let vastaukset: [Int: Vastaus]
    @Binding var nyt: Int
    let alusta: () -> Void
    private var kohdat: [Kyselykohta] { kysely.kohdat }

    var body: some View {
        List {
            Section { KyselynTiedot(kysely: kysely, alkupera: alkupera) }
            if let tulokset = Kysely.tulokset(kohdat, vastaukset) {
                Section {
                    ForEach(tulokset) { t in
                        NavigationLink(value: Puoluekohde(tulos: t, kohdat: kohdat, vastaukset: vastaukset)) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(t.puolue)
                                    Spacer()
                                    Text(t.osuus.kokonaisena).fontWeight(.semibold).monospacedDigit()
                                }
                                Osuuspalkki(osuus: t.osuus)
                            }
                        }
                    }
                } header: {
                    Text("Vastattuja väitteitä \(Kysely.vastattuja(vastaukset)) / \(kohdat.count)").textCase(nil)
                } footer: {
                    Text("\(lahimmat(tulokset)) Avaa puolue, niin näet perustelut.")
                }
                Section {
                    Text("Vertailu perustuu eduskunnan äänestyksiin\(kysely.vuosilta.map { " " + $0 } ?? ""), ei puolueiden ohjelmiin. Hallitus ja oppositio äänestävät usein ryhmänä, joten äänestys ei aina kerro puolueen omaa kantaa. Tulos ei ole äänestyssuositus.")
                    if tulokset.contains(where: { $0.puolue == "LIIK" }) { Text("Liike Nytillä on ollut vain yksi edustaja.") }
                    Text("Puolueet, joilla ei ole edustajia, puuttuvat vertailusta.")
                    Laskutapa(teksti: "Jokaisesta väitteestä lasketaan, kuinka suuri osa puolueen jaa- ja ei-äänistä oli sinun kannallasi. Tulos on näiden keskiarvo. Tyhjät, poissaolot ja ohittamasi väitteet eivät ole mukana.")
                }
                .font(.subheadline)
            } else {
                Section {
                    Text("Vastasit \(Kysely.vastattuja(vastaukset)) väitteeseen. Tulos näytetään, kun vastauksia on vähintään \(Kysely.vahintaan).")
                    Button("Palaa ensimmäiseen ohitettuun") {
                        nyt = kohdat.firstIndex { (vastaukset[$0.id] ?? .ohitettu) == .ohitettu } ?? 0
                    }
                }
            }
            Section {
                Button("Palaa väitteisiin") { nyt = kohdat.count - 1 }
                Button("Aloita alusta", role: .destructive, action: alusta)
            } footer: {
                Text("Vastaukset ovat vain puhelimen muistissa. Niitä ei lähetetä mihinkään, ja ne katoavat, kun sovellus suljetaan.")
            }
        }
    }

    private func lahimmat(_ tulokset: [Kyselytulos]) -> String {
        let nimet = Kysely.lahimmat(tulokset).map(\.puolue)
        let yleinen = "Alle viiden prosenttiyksikön ero tarkoittaa, että puolueet ovat suunnilleen yhtä lähellä."
        return nimet.count > 1 ? "\(nimet.formatted(.list(type: .and).locale(.suomi))) ovat suunnilleen yhtä lähellä sinua. \(yleinen)" : yleinen
    }
}

private struct PerusteluNakyma: View {
    let kohde: Puoluekohde

    var body: some View {
        List {
            Section {
                Text("\(kohde.tulos.osuus.kokonaisena), mukana \(kohde.tulos.vaitteita) väitettä")
                    .fontWeight(.semibold)
            }
            ForEach(kohde.kohdat) { k in
                Section(k.aihe) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(k.teksti).fontWeight(.semibold)
                        Text(vastaus(k))
                        if let a = k.aanet[kohde.tulos.puolue], a.jaa + a.ei > 0 {
                            Aanipalkki(a, nimi: kohde.tulos.puolue)
                        } else {
                            Text("\(kohde.tulos.puolue): ei jaa- eikä ei-ääniä").font(.footnote)
                        }
                        Text(k.selitys).font(.footnote).foregroundStyle(.secondary)
                    }
                    Aanestyslinkki(kohta: k)
                    Eduskuntalinkki(tunnus: k.aanestystunnus).font(.footnote)
                }
            }
        }
        .navigationTitle(kohde.tulos.puolue)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func vastaus(_ k: Kyselykohta) -> String {
        switch kohde.vastaukset[k.id] ?? .ohitettu {
        case .samaa: "Vastasit: samaa mieltä (\(k.samaaMielta == .jaa ? "jaa" : "ei"))"
        case .eri: "Vastasit: eri mieltä (\(k.samaaMielta == .jaa ? "ei" : "jaa"))"
        case .ohitettu: "Ohitit tämän, ei mukana tuloksessa"
        }
    }
}

/// Äänestyksen oma näkymä, tai eduskunnan sivu, jos sovelluksen aineisto on kyselyä vanhempi.
private struct Aanestyslinkki: View {
    let kohta: Kyselykohta

    var body: some View {
        let nimi = Text([Paivays.suomeksi(kohta.paiva), kohta.asiakirja].compactMap { $0 }.joined(separator: " · "))
            .font(.footnote)
        Lataus(avain: kohta.aanestystunnus) { try await $0.aanestys(tunnus: $1) } sisalto: { aanestys in
            if let aanestys {
                NavigationLink(value: aanestys) { nimi }
            } else if let lahde = kohta.lahde {
                Link(destination: lahde) { nimi }
            } else {
                nimi
            }
        }
    }
}

private extension Double {
    var kokonaisena: String { formatted(.percent.precision(.fractionLength(0)).locale(.suomi)) }
}

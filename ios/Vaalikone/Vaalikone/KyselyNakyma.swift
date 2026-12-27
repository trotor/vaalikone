import SwiftUI
import VaalikoneData

/// Kyselyt ja vastaukset. Vastaukset tallennetaan vain puhelimeen.
@MainActor @Observable
private final class KyselyMalli {
    private(set) var sarjat: [Kyselysarja]
    private(set) var muisti: Vastausmuisti
    private(set) var tallennusvirhe = false
    var polku = NavigationPath()

    @ObservationIgnored private let lahde = Kyselylahde(
        osoite: Kaynnistys.arvo("palvelin").flatMap(URL.init(string:)) ?? Kyselylahde.palvelin)
    @ObservationIgnored private let varasto: Vastausvarasto

    init() {
        let koe = Kaynnistys.arvo("vastaa").flatMap(Int.init)
        varasto = koe == nil ? Vastausvarasto()
            : Vastausvarasto(kansio: .temporaryDirectory.appending(path: UUID().uuidString))
        muisti = varasto.lue()
        sarjat = lahde.paikalliset()
        // Simulaattorikokeiluun: `-sarja talous -vastaa 12` vastaa 12 ensimmäiseen väitteeseen "samaa mieltä"
        if let id = Kaynnistys.arvo("sarja"), let sarja = sarjat.first(where: { $0.id == id }) {
            for kohta in sarja.kysely.kohdat.prefix(koe ?? 0) { muisti.vastaa(.samaa, kohta, sarja.kysely) }
            polku.append(sarja)
        }
    }

    func paivita() async {
        let uudet = await lahde.hae()
        if !Task.isCancelled { sarjat = uudet }
    }

    func vastaa(_ vastaus: Vastaus, _ kohta: Kyselykohta, _ kysely: Puoluekysely) {
        muisti.vastaa(vastaus, kohta, kysely)
        tallenna()
    }

    func aloitaAlusta(_ kysely: Puoluekysely) {
        muisti.aloitaAlusta(kysely)
        tallenna()
    }

    func poistaVastaukset() {
        muisti = Vastausmuisti()
        tallenna()
    }

    private func tallenna() {
        do {
            try varasto.tallenna(muisti)
            tallennusvirhe = false
        } catch {
            tallennusvirhe = true
        }
    }
}

/// Kyselyn valinta.
struct KyselyNakyma: View {
    @State private var malli = KyselyMalli()
    @State private var poistetaanko = false

    var body: some View {
        NavigationStack(path: $malli.polku) {
            List {
                if malli.sarjat.isEmpty {
                    ContentUnavailableView("Kyselyitä ei voi avata", systemImage: "exclamationmark.triangle")
                } else {
                    Section {
                        ForEach(malli.sarjat) { sarja in
                            NavigationLink(value: sarja) { Sarjarivi(kysely: sarja.kysely, kaytyja: malli.muisti.kaytyja(sarja.kysely)) }
                        }
                    } header: {
                        Text("Vastaa väitteisiin ja vertaa kantojasi siihen, miten puolueet äänestivät eduskunnassa.")
                            .font(.subheadline).textCase(nil).padding(.bottom, 4)
                    } footer: {
                        Text("Sama väite voi olla useassa kyselyssä. Se käyttää samaa vastausta, ja voit vaihtaa sen.")
                    }
                }
                if !malli.muisti.onTyhja {
                    Section {
                        Button("Poista kaikki vastaukset", role: .destructive) { poistetaanko = true }
                    } footer: {
                        Vastausseloste(virhe: malli.tallennusvirhe)
                    }
                }
            }
            .navigationTitle("Kyselyt")
            .confirmationDialog("Poistetaanko vastaukset kaikista kyselyistä?", isPresented: $poistetaanko, titleVisibility: .visible) {
                Button("Poista vastaukset", role: .destructive) { malli.poistaVastaukset() }
            }
            // Avattu kysely ei vaihdu kesken vastaamisen, vaikka palvelimelta tulisi uusi versio
            .navigationDestination(for: Kyselysarja.self) { KyselySivu(malli: malli, sarja: $0) }
            .navigationDestination(for: Puoluekohde.self) { PerusteluNakyma(kohde: $0) }
            .kohteet()
            .tietojaPainike()
        }
        // Pinossa eikä sisällössä: sisällön vaihtuminen käynnistäisi haun uudelleen
        .task { await malli.paivita() }
    }
}

private struct Sarjarivi: View {
    let kysely: Puoluekysely
    let kaytyja: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kysely.nimi).font(.headline)
            Text(kysely.kuvaus ?? "Väitteitä eri aiheista.").font(.subheadline)
            Text("\(kysely.kohdat.count) väitettä, noin \(kysely.minuutteja) min\(kysely.luonnos ? ", luonnos" : "")")
                .font(.footnote).foregroundStyle(.secondary)
            if kaytyja >= kysely.kohdat.count {
                Text("\(Image(systemName: "checkmark.circle")) Valmis, avaa tulos").font(.footnote.weight(.semibold))
                    .accessibilityLabel("Valmis, avaa tulos")
            } else if kaytyja > 0 {
                Text("\(Image(systemName: "circle.lefthalf.filled")) Kesken, \(kaytyja) / \(kysely.kohdat.count) käyty läpi")
                    .font(.footnote.weight(.semibold))
                    .accessibilityLabel("Kesken, \(kaytyja) / \(kysely.kohdat.count) käyty läpi")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct Vastausseloste: View {
    let virhe: Bool

    var body: some View {
        Text(virhe ? "Vastauksia ei voitu tallentaa. Ne katoavat, kun sovellus suljetaan. Niitä ei lähetetä mihinkään."
            : "Vastaukset tallennetaan vain tähän puhelimeen. Niitä ei lähetetä mihinkään eikä varmuuskopioida.")
    }
}

/// Yhden kyselyn väitteet yksi kerrallaan ja lopuksi tulos.
private struct KyselySivu: View {
    let malli: KyselyMalli
    let sarja: Kyselysarja
    @State private var nyt: Int

    init(malli: KyselyMalli, sarja: Kyselysarja) {
        self.malli = malli
        self.sarja = sarja
        _nyt = State(initialValue: malli.muisti.seuraava(sarja.kysely))
    }

    var body: some View {
        let kysely = sarja.kysely
        Group {
            if nyt < kysely.kohdat.count {
                let kohta = kysely.kohdat[nyt]
                VaiteNakyma(sarja: sarja, kohta: kohta, numero: nyt + 1, aiempi: malli.muisti.vastaukset[kohta.id],
                            muualta: malli.muisti.tuliMuualta(kohta, kysely),
                            vastaa: { malli.vastaa($0, kohta, kysely); nyt += 1 },
                            edellinen: { nyt -= 1 })
                    .id(nyt)
            } else {
                KyselytulosNakyma(sarja: sarja, vastaukset: malli.muisti.vastaukset, tallennusvirhe: malli.tallennusvirhe, nyt: $nyt) {
                    malli.aloitaAlusta(kysely)
                    nyt = 0
                }
            }
        }
        .navigationTitle(kysely.nimi)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Luonnosmerkintä, päivitysaika ja se, voiko palvelimella olla uudempi versio.
private struct KyselynTiedot: View {
    let sarja: Kyselysarja

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if sarja.kysely.luonnos {
                Label("Luonnos: väitteiden sanamuotoja ei ole vielä tarkistettu.", systemImage: "pencil.and.outline")
            }
            Text("Päivitetty \(Paivays.suomeksi(sarja.kysely.paivitetty) ?? sarja.kysely.paivitetty)")
            if !sarja.tarkistettu {
                Label("Uusinta versiota ei ole vielä saatu tarkistettua. Tämä on \(sarja.alkupera == .valimuisti ? "viimeksi haettu" : "sovelluksen mukana tullut") versio.",
                      systemImage: "wifi.slash")
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}

private struct VaiteNakyma: View {
    let sarja: Kyselysarja
    let kohta: Kyselykohta
    let numero: Int
    /// Näkyy, kun väitteeseen palataan tai siihen on vastattu toisessa kyselyssä.
    let aiempi: Vastaus?
    let muualta: Bool
    let vastaa: (Vastaus) -> Void
    let edellinen: () -> Void
    @Environment(\.dynamicTypeSize) private var tekstikoko
    @Environment(\.verticalSizeClass) private var korkeus
    private var kysely: Puoluekysely { sarja.kysely }

    var body: some View {
        // Suurella tekstillä ja vaaka-asennossa painikkeet peittäisivät väitteen, joten ne tulevat sen perään
        let perassa = tekstikoko.isAccessibilitySize || korkeus == .compact
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                KyselynTiedot(sarja: sarja)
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
                if muualta {
                    Label("Vastasit tähän jo toisessa kyselyssä. Jatka samalla vastauksella tai vaihda se.", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline)
                }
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
            let rivi = tekstikoko.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20)) : AnyLayout(HStackLayout(spacing: 24))
            rivi {
                Button("Edellinen", systemImage: "chevron.left", action: edellinen).disabled(numero == 1)
                if !tekstikoko.isAccessibilitySize { Spacer() }
                Button("Ohita") { vastaa(.ohitettu) }
                if let aiempi, aiempi != .ohitettu { Button("Jatka") { vastaa(aiempi) } }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
    let vastaukset: [String: Vastaus]
}

private struct KyselytulosNakyma: View {
    let sarja: Kyselysarja
    let vastaukset: [String: Vastaus]
    let tallennusvirhe: Bool
    @Binding var nyt: Int
    let alusta: () -> Void
    private var kysely: Puoluekysely { sarja.kysely }
    private var kohdat: [Kyselykohta] { kysely.kohdat }

    var body: some View {
        List {
            Section { KyselynTiedot(sarja: sarja) }
            if let tulokset = Kysely.tulokset(kohdat, vastaukset) {
                // Tasatuloksessa järjestys ei kerro mitään, joten puolueet ovat aakkosjärjestyksessä
                let lahimmat = Kysely.lahimmat(tulokset).sorted { $0.puolue < $1.puolue }
                let muut = tulokset.filter { !lahimmat.contains($0) }
                Section {
                    ForEach(lahimmat, content: rivi)
                } header: {
                    Text(lahimmat.count > 1 ? "Tasatulos: yhtä lähellä sinua" : "Lähimpänä sinua").textCase(nil)
                } footer: {
                    if lahimmat.count > 1 {
                        Text("Näiden ero on alle viisi prosenttiyksikköä, joten kysely ei erota niitä toisistaan.")
                    }
                }
                if !muut.isEmpty {
                    Section {
                        ForEach(muut, content: rivi)
                    } header: {
                        Text("Muut puolueet").textCase(nil)
                    } footer: {
                        Text("Vastasit \(Kysely.vastattuja(kohdat, vastaukset)) väitteeseen, väitteitä on \(kohdat.count). Alle viiden prosenttiyksikön ero on tasatulos. Avaa puolue, niin näet perustelut.")
                    }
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
                    Text("Vastasit \(Kysely.vastattuja(kohdat, vastaukset)) väitteeseen. Tulos näytetään, kun vastauksia on vähintään \(Kysely.vahintaan).")
                    Button("Palaa ensimmäiseen ohitettuun") {
                        nyt = kohdat.firstIndex { (vastaukset[$0.id] ?? .ohitettu) == .ohitettu } ?? 0
                    }
                }
            }
            Section {
                Button("Palaa väitteisiin") { nyt = kohdat.count - 1 }
                Button("Aloita alusta", role: .destructive, action: alusta)
            } footer: {
                Vastausseloste(virhe: tallennusvirhe)
            }
        }
    }

    private func rivi(_ t: Kyselytulos) -> some View {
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
                Eduskuntalinkki(aanestys: aanestys).font(.footnote)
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

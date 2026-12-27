import SwiftUI
import VaalikoneData

/// Väitteet yksi kerrallaan. Vastaukset ovat vain muistissa: niitä ei tallenneta eikä lähetetä.
struct KyselyNakyma: View {
    var body: some View {
        NavigationStack {
            Lataus(avain: 0) { kanta, _ in try await kanta.kyselykohdat(Vaite.kaikki()) } sisalto: {
                KyselySisalto(kohdat: $0)
            }
            .navigationTitle("Kysely")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Puoluekohde.self) { PerusteluNakyma(kohde: $0) }
            .kohteet()
            .tietojaPainike()
        }
    }
}

private struct KyselySisalto: View {
    let kohdat: [Kyselykohta]
    @State private var vastaukset: [String: Vastaus]
    @State private var nyt: Int

    /// Simulaattorikokeiluun: `-vastaa 20` vastaa 20 ensimmäiseen väitteeseen "samaa mieltä", loput ohitetaan.
    init(kohdat: [Kyselykohta]) {
        self.kohdat = kohdat
        let maara = Kaynnistys.arvo("vastaa").flatMap(Int.init)
        _vastaukset = State(initialValue: maara.map { maara in
            Dictionary(uniqueKeysWithValues: kohdat.enumerated().map { ($1.id, $0 < maara ? .samaa : .ohitettu) })
        } ?? [:])
        _nyt = State(initialValue: maara == nil ? 0 : kohdat.count)
    }

    var body: some View {
        if nyt < kohdat.count {
            let kohta = kohdat[nyt]
            VaiteNakyma(kohta: kohta, numero: nyt + 1, yhteensa: kohdat.count, aiempi: vastaukset[kohta.id],
                        vastaa: { vastaukset[kohta.id] = $0; nyt += 1 }, edellinen: { nyt -= 1 })
                .id(nyt)
        } else {
            KyselytulosNakyma(kohdat: kohdat, vastaukset: vastaukset, nyt: $nyt) {
                vastaukset = [:]
                nyt = 0
            }
        }
    }
}

private struct Luonnos: View {
    var body: some View {
        Label("Luonnos: väitteiden sanamuotoja ei ole vielä tarkistettu.", systemImage: "pencil.and.outline")
            .font(.footnote).foregroundStyle(.secondary)
    }
}

private struct VaiteNakyma: View {
    let kohta: Kyselykohta
    let numero: Int
    let yhteensa: Int
    /// Näkyy, kun väitteeseen palataan.
    let aiempi: Vastaus?
    let vastaa: (Vastaus) -> Void
    let edellinen: () -> Void
    @Environment(\.dynamicTypeSize) private var tekstikoko

    var body: some View {
        // Suurella tekstillä painikkeet peittäisivät väitteen, joten ne tulevat sen perään
        let suuri = tekstikoko.isAccessibilitySize
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Luonnos()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Väite \(numero) / \(yhteensa)").font(.subheadline).monospacedDigit()
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(numero - 1), total: Double(yhteensa)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(kohta.vaite.aihe).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Text(kohta.vaite.teksti).font(.title2.bold())
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                if suuri { painikkeet }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            if !suuri { painikkeet.padding().background(.bar) }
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
    let vastaukset: [String: Vastaus]
}

private struct KyselytulosNakyma: View {
    let kohdat: [Kyselykohta]
    let vastaukset: [String: Vastaus]
    @Binding var nyt: Int
    let alusta: () -> Void

    var body: some View {
        List {
            Section { Luonnos() }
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
                    Text("Vertailu perustuu eduskunnan äänestyksiin vuosilta 2020–2025, ei puolueiden ohjelmiin. Hallitus ja oppositio äänestävät usein ryhmänä, joten äänestys ei aina kerro puolueen omaa kantaa. Tulos ei ole äänestyssuositus.")
                    Text("Liike Nytillä on ollut vain yksi edustaja. Puolueet, joilla ei ole edustajia, puuttuvat vertailusta.")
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
                Text("Vastaukset ovat vain puhelimen muistissa ja katoavat, kun sovellus suljetaan.")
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
                Section(k.vaite.aihe) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(k.vaite.teksti).fontWeight(.semibold)
                        Text(vastaus(k))
                        if let a = k.aanet[kohde.tulos.puolue], a.jaa + a.ei > 0 {
                            Aanipalkki(a, nimi: kohde.tulos.puolue)
                        } else {
                            Text("\(kohde.tulos.puolue): ei jaa- eikä ei-ääniä").font(.footnote)
                        }
                        Text(k.vaite.selitys).font(.footnote).foregroundStyle(.secondary)
                    }
                    NavigationLink(value: k.aanestys) {
                        Text([k.aanestys.paiva, k.aanestys.asiakirja].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote)
                    }
                }
            }
        }
        .navigationTitle(kohde.tulos.puolue)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func vastaus(_ k: Kyselykohta) -> String {
        switch kohde.vastaukset[k.id] ?? .ohitettu {
        case .samaa: "Vastasit: samaa mieltä (\(k.vaite.samaaMielta == .jaa ? "jaa" : "ei"))"
        case .eri: "Vastasit: eri mieltä (\(k.vaite.samaaMielta == .jaa ? "ei" : "jaa"))"
        case .ohitettu: "Ohitit tämän, ei mukana tuloksessa"
        }
    }
}

private extension Double {
    var kokonaisena: String { formatted(.percent.precision(.fractionLength(0)).locale(.suomi)) }
}

import SwiftUI
import VaalikoneData

struct AanestyksetNakyma: View {
    private struct Avain: Equatable, Sendable {
        var kysely: String
        var raja: Int
    }

    @State private var kysely = Kaynnistys.arvo("kysely") ?? ""
    @State private var raja = 50

    var body: some View {
        NavigationStack {
            List {
                Lataus(avain: Avain(kysely: kysely, raja: raja), viive: .milliseconds(250)) { kanta, a in
                    (try await kanta.aanestykset(.init(kausi: .kaikki, kysely: a.kysely), raja: a.raja),
                     try await kanta.aanestyshaunKuvaus(a.kysely))
                } sisalto: { sivu, ehto in
                    if sivu.tulokset.isEmpty {
                        ContentUnavailableView("Ei äänestyksiä", systemImage: "magnifyingglass",
                                               description: Text("Haku etsii asian ja äänestyksen otsikoista. Kokeile toista sanaa tai asiakirjan tunnusta, esimerkiksi HE 113/2025."))
                    } else {
                        Section {
                            ForEach(sivu.tulokset) { a in
                                NavigationLink(value: a) {
                                    AanestysRivi(aanestys: a) { Aanipalkki(a.tulos) }
                                }
                            }
                            LisaaPainike(naytetty: sivu.tulokset.count, yhteensa: sivu.yhteensa, raja: $raja)
                        } header: {
                            Text("\(sivu.yhteensa.ryhmitelty) äänestystä, uusin ensin\(ehto.map { ", haku \($0)" } ?? "")")
                                .textCase(nil)
                        } footer: {
                            AineistonPaiva()
                        }
                    }
                }
            }
            .navigationTitle("Äänestykset")
            .searchable(text: $kysely, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Hae asiasta tai tunnuksella")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: kysely) { raja = 50 }
            .kohteet()
            .tietojaPainike()
        }
    }
}

struct AanestysNakyma: View {
    let aanestys: Aanestys

    var body: some View {
        List {
            Section("Asia") {
                Text(aanestys.asia)
                if let asiakirja = aanestys.asiakirja { LabeledContent("Asiakirja", value: asiakirja) }
                if let vaihe = aanestys.vaihe { LabeledContent("Käsittelyvaihe", value: vaihe) }
                LabeledContent("Päivä", value: aanestys.paiva)
                Eduskuntalinkki(tunnus: aanestys.tunnus)
            }
            Section {
                if let v = aanestys.vaihtoehdot {
                    vaihtoehto("Jaa", v.jaa, .jaa)
                    vaihtoehto("Ei", v.ei, .ei)
                } else {
                    Text(aanestys.otsikko).fontWeight(.semibold)
                }
            } header: {
                Text("Mistä äänestettiin")
            } footer: {
                Text("Jaa ei aina tarkoita asian kannattamista: vastakkain voi olla kaksi muutosehdotusta tai lausumaa.")
            }
            Section("Tulos") {
                Aanipalkki(aanestys.tulos, nimi: tulos)
                LabeledContent("Tyhjää", value: "\(aanestys.tulos.tyhja)")
                LabeledContent("Poissa", value: "\(aanestys.tulos.poissa)")
            }
            Section("Ryhmien äänet") {
                Lataus(avain: aanestys.id) { try await $0.ryhmat(aanestys: $1) } sisalto: { ryhmat in
                    ForEach(ryhmat) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Aanipalkki(r.aanet, nimi: r.puolue ?? r.nimi)
                            Text("Tyhjää \(r.aanet.tyhja), poissa \(r.aanet.poissa)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("Äänestys")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var tulos: String {
        let t = aanestys.tulos
        return t.jaa == t.ei ? "Äänet menivät tasan" : t.jaa > t.ei ? "Jaa voitti" : "Ei voitti"
    }

    private func vaihtoehto(_ nimi: String, _ teksti: String, _ vari: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "square.fill").foregroundStyle(vari).imageScale(.small).accessibilityHidden(true)
            Text("\(Text(nimi).bold()): \(teksti)")
        }
    }
}

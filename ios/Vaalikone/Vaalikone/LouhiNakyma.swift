import Charts
import SwiftUI
import VaalikoneData

struct LouhiNakyma: View {
    private enum Kohde: String, Hashable { case aihe, parit, hajonta, rintamat, lupaus }
    @State private var polku = NavigationPath(Kaynnistys.arvo("louhi").flatMap(Kohde.init).map { [$0] } ?? [])

    var body: some View {
        NavigationStack(path: $polku) {
            List {
                Section {
                    linkki(.lupaus, "Lupaus ja äänestys", "Mitä puolue sanoi ohjelmassaan ja miten sen ryhmä äänesti samasta aiheesta",
                           "text.quote")
                    linkki(.aihe, "Aihe ajassa", "Kuinka usein aihe on esillä ryhmäpuheenvuoroissa, vuosittain ja puolueittain",
                           "chart.bar.xaxis")
                    linkki(.parit, "Ketkä äänestävät samoin", "Kuinka usein kahden puolueen enemmistöt olivat samalla kannalla",
                           "arrow.triangle.merge")
                    linkki(.hajonta, "Rivit hajosivat", "Äänestykset, joissa sama ryhmä äänesti sekä jaa että ei",
                           "arrow.triangle.branch")
                    linkki(.rintamat, "Hallitus ja oppositio", "Äänestykset, joissa hallituksen tai opposition ryhmät olivat eri kannoilla",
                           "rectangle.split.2x1")
                } footer: {
                    AineistonPaiva()
                }
            }
            .navigationTitle("Tutki")
            .navigationDestination(for: Kohde.self) { kohde in
                switch kohde {
                case .aihe: AiheNakyma()
                case .parit: ParitNakyma()
                case .hajonta: HajontaNakyma()
                case .rintamat: RintamatNakyma()
                case .lupaus: LupausNakyma()
                }
            }
            .navigationDestination(for: Puheenvuorokohde.self) { PuheenvuorotNakyma(kohde: $0) }
            .navigationDestination(for: Parikohde.self) { ErimielisyydetNakyma(kohde: $0) }
            .kohteet()
            .tietojaPainike()
        }
    }

    private func linkki(_ kohde: Kohde, _ otsikko: String, _ kuvaus: String, _ kuva: String) -> some View {
        NavigationLink(value: kohde) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(otsikko).font(.headline)
                    Text(kuvaus).font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: kuva)
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Aihe ajassa

struct Puheenvuorokohde: Hashable {
    let ehto: Hakuehto
    var puolue: String?
    var vuosi: Int?
}

struct AiheNakyma: View {
    private struct Avain: Equatable, Sendable {
        var kysely: String
        var vuosi: Int?
    }

    private struct Tulos: Sendable {
        var ehto: Hakuehto
        var vuodet: [Vuosiosuus]
        var puolueet: [Puolueosuus]
    }

    @State private var kysely = Kaynnistys.arvo("kysely") ?? "ydinvoima"
    @State private var vuosi: Int?

    var body: some View {
        List {
            Lataus(avain: Avain(kysely: kysely, vuosi: vuosi), viive: .milliseconds(250)) { kanta, a -> Tulos? in
                guard let ehto = try await kanta.aiheenEhto(a.kysely) else { return nil }
                return Tulos(ehto: ehto, vuodet: try await kanta.aiheVuosittain(ehto),
                             puolueet: try await kanta.aihePuolueittain(ehto, vuosi: a.vuosi))
            } sisalto: { tulos in
                if let tulos, tulos.vuodet.contains(where: { $0.osuus.osumat > 0 }) {
                    sisalto(tulos)
                } else {
                    ContentUnavailableView("Ei osumia ryhmäpuheenvuoroissa", systemImage: "chart.bar.xaxis",
                                           description: Text(tulos.map { "Haku \($0.ehto.kuvaus)" }
                                               ?? "Kirjoita aihe, jossa on vähintään yksi kolmen kirjaimen sana."))
                }
            }
        }
        .navigationTitle("Aihe ajassa")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $kysely, placement: .navigationBarDrawer(displayMode: .always), prompt: "Aihe")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: kysely) { vuosi = nil }
    }

    @ViewBuilder private func sisalto(_ tulos: Tulos) -> some View {
        Section {
            VuosiKaavio(vuodet: tulos.vuodet, valittu: $vuosi)
            // Samat luvut taulukkona: pienikin vuosi näkyy, ja rivistä pääsee puheenvuoroihin
            ForEach(tulos.vuodet.reversed()) { v in
                NavigationLink(value: Puheenvuorokohde(ehto: tulos.ehto, vuosi: v.vuosi)) {
                    Lukurivi(nimi: String(v.vuosi), osuus: v.osuus)
                }
                .disabled(v.osuus.osumat == 0)
            }
        } header: {
            Text("Osuus vuoden ryhmäpuheenvuoroista, haku \(tulos.ehto.kuvaus)").textCase(nil)
        }
        Section {
            let suurin = tulos.puolueet.map(\.osuus.arvo).max() ?? 0
            ForEach(tulos.puolueet) { p in
                NavigationLink(value: Puheenvuorokohde(ehto: tulos.ehto, puolue: p.puolue, vuosi: vuosi)) {
                    VStack(spacing: 4) {
                        Lukurivi(nimi: p.puolue, osuus: p.osuus)
                        Osuuspalkki(osuus: p.osuus.arvo, enintaan: suurin)
                    }
                }
                .disabled(p.osuus.osumat == 0)
            }
        } header: {
            HStack {
                Text("Puolueittain, \(vuosi.map(String.init) ?? "kaikki vuodet")").textCase(nil)
                Spacer()
                if vuosi != nil { Button("Kaikki vuodet") { vuosi = nil }.font(.footnote).textCase(nil) }
            }
        }
        Section {
            Laskutapa(teksti: "Puheenvuorot, joissa jokin sana alkaa hakuehdolla \(tulos.ehto.kuvaus), jaettuna kaikilla saman vuoden ryhmäpuheenvuoroilla. Puolueittain jakajana ovat puolueen omat ryhmäpuheenvuorot. Vuosien aineistot ovat erikokoisia, joten vertaa osuuksia ja katso myös lukumäärä. Maininta ei kerro, kannattaako puolue asiaa.")
        }
    }
}

struct VuosiKaavio: View {
    let vuodet: [Vuosiosuus]
    @Binding var valittu: Int?
    @ScaledMetric private var korkeus = 180.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(selite).font(.footnote).foregroundStyle(.secondary)
            Chart(vuodet) { v in
                BarMark(x: .value("Vuosi", String(v.vuosi)), y: .value("Osuus", v.osuus.arvo), width: .ratio(0.6))
                    .foregroundStyle(Color.jaa.opacity(valittu == nil || valittu == v.vuosi ? 1 : 0.35))
                    .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(String(v.vuosi))
                    .accessibilityValue("\(v.osuus.prosentti), \(v.osuus.luvut)")
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) {
                    AxisGridLine()
                    AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent.percent
                        .precision(.fractionLength(0)).locale(.suomi))
                }
            }
            .chartXAxis { AxisMarks { AxisValueLabel() } }
            // chartXSelection reagoi listassa vain vetoon, ei napautukseen
            .chartGesture { kaavio in
                SpatialTapGesture().onEnded { napautus in
                    guard let v = kaavio.value(atX: napautus.location.x, as: String.self).flatMap(Int.init) else { return }
                    valittu = valittu == v ? nil : v
                }
            }
            .frame(height: min(korkeus, 280))
        }
        .padding(.vertical, 4)
    }

    private var selite: String {
        guard let v = vuodet.first(where: { $0.vuosi == valittu }) else {
            return "Kosketa pylvästä, niin näet vuoden puolueittain."
        }
        return "\(v.vuosi): \(v.osuus.prosentti), \(v.osuus.luvut) puheenvuoroa"
    }
}

struct PuheenvuorotNakyma: View {
    let kohde: Puheenvuorokohde
    @State private var raja = 50

    private struct Avain: Equatable, Sendable {
        var kohde: Puheenvuorokohde
        var raja: Int
    }

    var body: some View {
        List {
            Lataus(avain: Avain(kohde: kohde, raja: raja)) {
                try await $0.hae(ehto: $1.kohde.ehto,
                                 rajaus: .init(puolue: $1.kohde.puolue, tyypit: [.puheenvuoro], vuosi: $1.kohde.vuosi),
                                 raja: $1.raja)
            } sisalto: { sivu in
                Section {
                    ForEach(sivu.tulokset) { t in
                        NavigationLink(value: Dokumenttikohde(dokumentti: t.dokumentti, termit: kohde.ehto.termit)) {
                            DokumenttiRivi(dokumentti: t.dokumentti, kohta: t.kohta)
                        }
                    }
                    LisaaPainike(naytetty: sivu.tulokset.count, yhteensa: sivu.yhteensa, raja: $raja)
                } header: {
                    Text("\(sivu.yhteensa.ryhmitelty) ryhmäpuheenvuoroa, haku \(kohde.ehto.kuvaus)").textCase(nil)
                }
            }
        }
        .navigationTitle([kohde.puolue, kohde.vuosi.map(String.init)].compactMap { $0 }.joined(separator: " "))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Ketkä äänestävät samoin

struct Parikohde: Hashable {
    let pari: Puoluepari
    let rajaus: Aanestysrajaus
}

/// Kauden ja talousarvioäänestysten rajaus; aihe kirjoitetaan hakukenttään.
struct RajausOsio: View {
    @Binding var rajaus: Aanestysrajaus
    @Environment(\.dynamicTypeSize) private var tekstikoko

    var body: some View {
        let aika = Picker("Aika", selection: $rajaus.kausi) {
            ForEach(Kausi.allCases) { Text($0.nimi).tag($0) }
        }
        // Valikko katkaisisi kauden nimen suurella tekstillä
        if tekstikoko.isAccessibilitySize { aika.pickerStyle(.inline) } else { aika }
        Toggle("Talousarvion kohdat mukana", isOn: $rajaus.budjetti)
    }
}

struct ParitNakyma: View {
    @State private var rajaus = Aanestysrajaus(kysely: Kaynnistys.arvo("kysely") ?? "")
    @State private var puolue: String?

    var body: some View {
        List {
            Section { RajausOsio(rajaus: $rajaus) }
            Lataus(avain: rajaus, viive: .milliseconds(250)) { kanta, r in
                (try await kanta.puolueparit(r), try await kanta.aanestykset(r, raja: 0).yhteensa,
                 try await kanta.aanestyshaunKuvaus(r.kysely), r)
            } sisalto: { parit, aanestyksia, ehto, haettu in
                if parit.isEmpty {
                    ContentUnavailableView("Ei äänestyksiä", systemImage: "arrow.triangle.merge",
                                           description: Text(ehto.map { "Haku \($0)" } ?? "Muuta rajausta."))
                } else {
                    let puolueet = Set(parit.flatMap { [$0.a, $0.b] }).sorted()
                    let valittu = puolue.flatMap { puolueet.contains($0) ? $0 : nil }
                    Section {
                        Picker("Näytä parit", selection: Binding(get: { valittu }, set: { puolue = $0 })) {
                            Text("Kaikki").tag(String?.none)
                            ForEach(puolueet, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                        ForEach(parit.filter { valittu == nil || $0.a == valittu || $0.b == valittu }) { pari in
                            NavigationLink(value: Parikohde(pari: pari, rajaus: haettu)) { rivi(pari) }
                                .disabled(pari.eri == 0)
                        }
                    } header: {
                        Text("\(aanestyksia.ryhmitelty) äänestystä\(ehto.map { ", haku \($0)" } ?? "")").textCase(nil)
                    } footer: {
                        Text("Avaa pari, niin näet äänestykset, joissa kannat erosivat.")
                    }
                    Section {
                        Laskutapa(teksti: "Ryhmän kanta on se, kumpaa se äänesti enemmän, jaa vai ei. Osuus kertoo, kuinka monessa äänestyksessä kahden ryhmän kanta oli sama. Mukana ovat vain äänestykset, joissa kummallakin ryhmällä oli kanta: tasatilanteet ja pelkät tyhjät tai poissaolot jäävät pois. Siksi äänestysten määrä vaihtelee pareittain. Valtaosa äänestyksistä koskee talousarvion kohtia, ja ne voi rajata pois. Luku ei kerro, miksi ryhmät äänestivät samoin.")
                    }
                }
            }
        }
        .navigationTitle("Ketkä äänestävät samoin")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $rajaus.kysely, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Rajaa aiheeseen")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }

    private func rivi(_ pari: Puoluepari) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Lukurivi(nimi: "\(pari.a) – \(pari.b)", osuus: pari.samaa, korosta: true)
            Osuuspalkki(osuus: pari.samaa.arvo)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ErimielisyydetNakyma: View {
    private struct Avain: Equatable, Sendable {
        var kohde: Parikohde
        var raja: Int
    }

    let kohde: Parikohde
    @State private var raja = 50

    var body: some View {
        List {
            Lataus(avain: Avain(kohde: kohde, raja: raja)) {
                try await $0.erimielisyydet($1.kohde.pari.a, $1.kohde.pari.b, rajaus: $1.kohde.rajaus, raja: $1.raja)
            } sisalto: { sivu in
                Section {
                    ForEach(sivu.tulokset) { e in
                        NavigationLink(value: e.aanestys) {
                            AanestysRivi(aanestys: e.aanestys) {
                                Aanipalkki(e.a, nimi: kohde.pari.a)
                                Aanipalkki(e.b, nimi: kohde.pari.b)
                            }
                        }
                    }
                    LisaaPainike(naytetty: sivu.tulokset.count, yhteensa: sivu.yhteensa, raja: $raja)
                } header: {
                    Text("Kannat erosivat \(sivu.yhteensa.ryhmitelty) äänestyksessä, uusin ensin").textCase(nil)
                } footer: {
                    Text("Katso otsikosta, mitä jaa ja ei tarkoittavat. Jaa ei aina tarkoita esityksen kannattamista.")
                }
            }
        }
        .navigationTitle("\(kohde.pari.a) – \(kohde.pari.b)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Rivit hajosivat

struct HajontaNakyma: View {
    private struct Avain: Equatable, Sendable {
        var rajaus: Aanestysrajaus
        var puolue: String?
        var raja: Int
    }

    @State private var rajaus = Aanestysrajaus(kysely: Kaynnistys.arvo("kysely") ?? "")
    @State private var puolue: String?
    @State private var raja = 50

    var body: some View {
        List {
            Section {
                RajausOsio(rajaus: $rajaus)
                PuolueValitsin(otsikko: "Ryhmä", kaikki: "Kaikki ryhmät", valinta: $puolue)
            }
            Lataus(avain: Avain(rajaus: rajaus, puolue: puolue, raja: raja), viive: .milliseconds(250)) { kanta, a in
                (try await kanta.hajonnat(a.rajaus, puolue: a.puolue, raja: a.raja),
                 try await kanta.aanestyshaunKuvaus(a.rajaus.kysely))
            } sisalto: { sivu, ehto in
                if sivu.tulokset.isEmpty {
                    ContentUnavailableView("Ei hajontaa", systemImage: "arrow.triangle.branch",
                                           description: Text("Näillä rajauksilla yksikään ryhmä ei äänestänyt sekä jaa että ei."))
                } else {
                    Section {
                        ForEach(sivu.tulokset) { h in
                            NavigationLink(value: h.aanestys) {
                                AanestysRivi(aanestys: h.aanestys) { Aanipalkki(h.aanet, nimi: h.puolue) }
                            }
                        }
                        LisaaPainike(naytetty: sivu.tulokset.count, yhteensa: sivu.yhteensa, raja: $raja)
                    } header: {
                        Text("\(sivu.yhteensa.ryhmitelty) tapausta, suurin hajonta ensin\(ehto.map { ", haku \($0)" } ?? "")")
                            .textCase(nil)
                    }
                    Section {
                        Laskutapa(teksti: "Mukana ovat äänestykset, joissa saman ryhmän sisällä annettiin sekä jaa- että ei-ääniä. Järjestys on ryhmän vähemmistöön jääneiden äänten määrä, sitten niiden osuus. Suurissa ryhmissä määrä voi olla suurempi jo ryhmän koon takia. Sama äänestys voi näkyä usean ryhmän kohdalla. Luku ei kerro hajonnan syytä.")
                    }
                }
            }
        }
        .navigationTitle("Rivit hajosivat")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $rajaus.kysely, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Rajaa aiheeseen")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: rajaus) { raja = 50 }
        .onChange(of: puolue) { raja = 50 }
    }
}

// MARK: - Hallitus ja oppositio

struct RintamatNakyma: View {
    private struct Avain: Equatable, Sendable {
        var rajaus: Aanestysrajaus
        var puoli: Puoli
        var raja: Int
    }

    @State private var rajaus = Aanestysrajaus(kysely: Kaynnistys.arvo("kysely") ?? "", budjetti: false)
    @State private var puoli = Puoli.hallitus
    @State private var raja = 50

    var body: some View {
        List {
            Section {
                Picker("Kumpi rikkoutui", selection: $puoli) {
                    ForEach(Puoli.allCases) { Text($0.nimi).tag($0) }
                }
                .pickerStyle(.segmented)
                RajausOsio(rajaus: $rajaus)
            }
            Lataus(avain: Avain(rajaus: rajaus, puoli: puoli, raja: raja), viive: .milliseconds(250)) { kanta, a in
                (try await kanta.rintamat(a.rajaus, puoli: a.puoli, raja: a.raja),
                 try await kanta.aanestykset(a.rajaus, raja: 0).yhteensa,
                 try await kanta.aanestyshaunKuvaus(a.rajaus.kysely))
            } sisalto: { sivu, kaikki, ehto in
                if sivu.tulokset.isEmpty {
                    ContentUnavailableView("Ei äänestyksiä", systemImage: "rectangle.split.2x1",
                                           description: Text("Näillä rajauksilla ryhmät eivät olleet eri kannoilla."))
                } else {
                    Section {
                        ForEach(sivu.tulokset) { r in
                            NavigationLink(value: r.aanestys) {
                                AanestysRivi(aanestys: r.aanestys) {
                                    Text("\(puoli.nimi): jaa \(r.jaa.joined(separator: ", ")), ei \(r.ei.joined(separator: ", "))")
                                        .font(.footnote)
                                    Aanipalkki(r.hallitus, nimi: "Hallitus")
                                    Aanipalkki(r.oppositio, nimi: "Oppositio")
                                }
                            }
                        }
                        LisaaPainike(naytetty: sivu.tulokset.count, yhteensa: sivu.yhteensa, raja: $raja)
                    } header: {
                        Text("\(sivu.yhteensa.ryhmitelty) / \(kaikki.ryhmitelty) äänestystä, uusin ensin\(ehto.map { ", haku \($0)" } ?? "")")
                            .textCase(nil)
                    }
                    Section {
                        Laskutapa(teksti: "Rintama rikkoutui, kun saman puolen ryhmistä ainakin yksi äänesti enemmän jaa ja ainakin yksi enemmän ei. Ryhmän sisäiset yksittäiset poikkeamat eivät riitä: ne näkyvät kohdassa Rivit hajosivat. Hallituspuolueet ovat äänestyspäivän hallituksen puolueet: 20.6.2023 alkaen KOK, PS, RKP ja KD, sitä ennen 7.6.2019 alkaen SDP, KESK, VIHR, VAS ja RKP. Mukana eivät ole tätä vanhemmat äänestykset eivätkä 4.–10.12.2019 äänestykset, joihin eduskunta ei ole merkinnyt hallitusryhmiä, koska hallitus oli vaihtumassa. Oppositiopuolueilla ei ole yhteistä ohjelmaa, joten niiden eri kannat ovat tavallisia. Luku ei kerro, miksi ryhmät äänestivät eri tavoin.")
                    }
                }
            }
        }
        .navigationTitle("Hallitus ja oppositio")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $rajaus.kysely, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Rajaa aiheeseen")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: rajaus) { raja = 50 }
        .onChange(of: puoli) { raja = 50 }
    }
}

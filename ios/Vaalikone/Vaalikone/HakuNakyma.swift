import SwiftUI
import VaalikoneData

struct HakuNakyma: View {
    private struct Avain: Equatable, Sendable {
        var kysely: String
        var rajaus: Hakurajaus
        var raja: Int
    }

    @State private var kysely = Kaynnistys.arvo("kysely") ?? ""
    @State private var rajaus = Hakurajaus()
    @State private var tyyppi: Dokumenttityyppi?
    @State private var raja = 50

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PuolueValitsin(otsikko: "Puolue", kaikki: "Kaikki puolueet", valinta: $rajaus.puolue)
                    Picker("Tyyppi", selection: $tyyppi) {
                        Text("Kaikki tyypit").tag(Dokumenttityyppi?.none)
                        ForEach(Dokumenttityyppi.allCases) { Text($0.nimi).tag(Dokumenttityyppi?.some($0)) }
                    }
                }
                if kysely.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        ForEach(["ydinvoima", "perintövero", "ilmastolaki", "lapsilisä"], id: \.self) { sana in
                            Button(sana) { kysely = sana }
                        }
                    } header: {
                        Text("Kokeile esimerkiksi")
                    } footer: {
                        AineistonPaiva()
                    }
                } else {
                    Lataus(avain: Avain(kysely: kysely, rajaus: rajaus, raja: raja), viive: .milliseconds(250)) {
                        try await $0.hae($1.kysely, rajaus: $1.rajaus, raja: $1.raja)
                    } sisalto: { tulokset($0) }
                }
            }
            .navigationTitle("Haku")
            .searchable(text: $kysely, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Hae ohjelmista ja puheista")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: kysely) { raja = 50 }
            .onChange(of: tyyppi) {
                rajaus.tyypit = tyyppi.map { [$0] } ?? []
                raja = 50
            }
            .onChange(of: rajaus.puolue) { raja = 50 }
            .kohteet()
            .tietojaPainike()
        }
    }

    @ViewBuilder private func tulokset(_ haku: Dokumenttihaku) -> some View {
        if haku.sivu.tulokset.isEmpty {
            Section {
                ContentUnavailableView("Ei osumia", systemImage: "magnifyingglass",
                                       description: Text(haku.ehto == nil
                                           ? "Kirjoita vähintään yksi kolmen kirjaimen sana."
                                           : "Kokeile lyhyempää sanaa tai poista rajaus."))
            }
        } else {
            Section {
                ForEach(haku.sivu.tulokset) { t in
                    NavigationLink(value: Dokumenttikohde(dokumentti: t.dokumentti, termit: haku.ehto?.termit ?? [])) {
                        DokumenttiRivi(dokumentti: t.dokumentti, kohta: t.kohta)
                    }
                }
                LisaaPainike(naytetty: haku.sivu.tulokset.count, yhteensa: haku.sivu.yhteensa, raja: $raja)
            } header: {
                Text("\(haku.sivu.yhteensa.ryhmitelty) dokumenttia, haku \(haku.ehto?.kuvaus ?? "")")
                    .textCase(nil)
            }
        }
    }
}

struct PuolueValitsin: View {
    let otsikko: String
    let kaikki: String
    @Binding var valinta: String?

    var body: some View {
        Lataus(avain: 0) { kanta, _ in try await kanta.puolueet() } sisalto: { puolueet in
            Picker(otsikko, selection: $valinta) {
                Text(kaikki).tag(String?.none)
                ForEach(puolueet) { Text("\($0.nimi) (\($0.lyhenne))").tag(String?.some($0.lyhenne)) }
            }
            .pickerStyle(.navigationLink)
        }
    }
}

struct DokumenttiNakyma: View {
    let kohde: Dokumenttikohde
    @State private var osuma = 0

    var body: some View {
        Lataus(avain: kohde) { kanta, kohde in
            Lukuteksti(try await kanta.teksti(dokumentti: kohde.dokumentti.id), termit: kohde.termit)
        } sisalto: { teksti in
            lukunakyma(teksti)
        }
        .navigationTitle(kohde.dokumentti.tyypinNimi)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let lahde = kohde.dokumentti.lahde {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: lahde) { Label("Avaa lähde", systemImage: "safari") }
                }
            }
        }
    }

    private func lukunakyma(_ teksti: Lukuteksti) -> some View {
        ScrollViewReader { vieritys in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    otsake
                    ForEach(teksti.kappaleet) { k in
                        Text(k.osuu ? korostettu(k.teksti, termit: kohde.termit) : AttributedString(k.teksti))
                            .id(k.id)
                            .textSelection(.enabled)
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) {
                if !teksti.osumat.isEmpty { osumapalkki(teksti, vieritys) }
            }
            .task {
                guard !teksti.osumat.isEmpty else { return }
                osuma = teksti.alku
                // Laiska lista tarvitsee yhden piirron ennen kuin siihen voi vierittää
                try? await Task.sleep(for: .milliseconds(50))
                vieritys.scrollTo(teksti.osumat[osuma], anchor: .center)
            }
        }
    }

    private var otsake: some View {
        let d = kohde.dokumentti
        return VStack(alignment: .leading, spacing: 6) {
            Text(d.otsikko).font(.title2.bold())
            Text([d.puolue ?? "Ei puoluetta", d.vuosi.map(String.init), d.julkaistu.map { "julkaistu \($0)" }]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            if let lahde = d.lahde {
                Link("Lähde: \(lahde.host() ?? lahde.absoluteString)", destination: lahde).font(.subheadline)
            }
            Divider()
        }
    }

    private func osumapalkki(_ teksti: Lukuteksti, _ vieritys: ScrollViewProxy) -> some View {
        func siirry(_ n: Int) {
            osuma = (osuma + n + teksti.osumat.count) % teksti.osumat.count
            withAnimation { vieritys.scrollTo(teksti.osumat[osuma], anchor: .center) }
        }
        return HStack {
            Text("Osuma \(osuma + 1) / \(teksti.osumat.count)").monospacedDigit()
            Spacer()
            Button("Edellinen osuma", systemImage: "chevron.up") { siirry(-1) }.padding(.horizontal, 12)
            Button("Seuraava osuma", systemImage: "chevron.down") { siirry(1) }
        }
        .labelStyle(.iconOnly)
        .font(.body.weight(.medium))
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
    }
}

import SwiftUI
import VaalikoneData

struct PuolueetNakyma: View {
    private enum Kohde: Hashable { case vertailu }
    @State private var polku = NavigationPath(Kaynnistys.arvo("vertaa") == nil ? [] : [Kohde.vertailu])

    var body: some View {
        NavigationStack(path: $polku) {
            List {
                Section {
                    NavigationLink(value: Kohde.vertailu) {
                        Label("Vertaa puolueita aiheesta", systemImage: "rectangle.split.2x1")
                    }
                } footer: {
                    Text("Näet 2–3 puolueen tekstikohdat rinnakkain.")
                }
                Lataus(avain: 0) { kanta, _ in try await kanta.puolueet() } sisalto: { puolueet in
                    Section {
                        ForEach(puolueet) { p in
                            NavigationLink(value: p) {
                                LabeledContent {
                                    Text(p.dokumentteja.ryhmitelty).monospacedDigit()
                                } label: {
                                    Text(p.nimi)
                                    Text(p.lyhenne)
                                }
                            }
                        }
                    } header: {
                        Text("Puolueet ja dokumenttien määrä").textCase(nil)
                    } footer: {
                        AineistonPaiva()
                    }
                }
            }
            .navigationTitle("Puolueet")
            .navigationDestination(for: Puolue.self) { PuolueNakyma(puolue: $0) }
            .navigationDestination(for: Kohde.self) { _ in VertailuNakyma() }
            .kohteet()
            .tietojaPainike()
        }
    }
}

struct PuolueNakyma: View {
    let puolue: Puolue

    var body: some View {
        List {
            if let sivusto = puolue.sivusto {
                Link(destination: sivusto) { Label(sivusto.host() ?? sivusto.absoluteString, systemImage: "safari") }
            }
            Lataus(avain: puolue.lyhenne) { try await $0.dokumentit(puolue: $1) } sisalto: { dokumentit in
                ForEach(Dokumenttityyppi.allCases) { tyyppi in
                    let omat = dokumentit.filter { $0.tyyppi == tyyppi.rawValue }
                    if !omat.isEmpty {
                        Section("\(tyyppi.nimi) (\(omat.count))") {
                            ForEach(omat) { d in
                                NavigationLink(value: Dokumenttikohde(dokumentti: d)) { DokumenttiRivi(dokumentti: d) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(puolue.nimi)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct VertailuNakyma: View {
    private enum Aineisto: String, CaseIterable, Identifiable {
        case kaikki = "Kaikki", ohjelmat = "Ohjelmat", puheet = "Puheet"
        var id: String { rawValue }
        var tyypit: Set<Dokumenttityyppi> {
            switch self {
            case .kaikki: []
            case .ohjelmat: Dokumenttityyppi.ohjelmat
            case .puheet: [.puheenvuoro]
            }
        }
    }

    private struct Avain: Equatable, Sendable {
        var kysely: String
        var puolueet: [String]
        var tyypit: Set<Dokumenttityyppi>
    }

    @State private var kysely = Kaynnistys.arvo("kysely") ?? ""
    @State private var valitut = Kaynnistys.arvo("vertaa")?.split(separator: ",").map(String.init) ?? []
    @State private var aineisto = Aineisto.kaikki

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                puoluevalinta
                Picker("Aineisto", selection: $aineisto) {
                    ForEach(Aineisto.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if valitut.count < 2 {
                    Ohje(teksti: "Valitse 2–3 puoluetta")
                } else if kysely.trimmingCharacters(in: .whitespaces).isEmpty {
                    Ohje(teksti: "Kirjoita aihe hakukenttään, esimerkiksi ydinvoima")
                } else {
                    Lataus(avain: Avain(kysely: kysely, puolueet: valitut, tyypit: aineisto.tyypit),
                           viive: .milliseconds(250)) {
                        try await $0.vertaa($1.kysely, puolueet: $1.puolueet, tyypit: $1.tyypit)
                    } sisalto: { VertailuTulokset(vertailu: $0) }
                }
            }
            .padding()
        }
        .navigationTitle("Vertailu")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $kysely, placement: .navigationBarDrawer(displayMode: .always), prompt: "Aihe")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }

    private var puoluevalinta: some View {
        Lataus(avain: 0) { kanta, _ in try await kanta.puolueet() } sisalto: { puolueet in
            Menu {
                ForEach(puolueet) { p in
                    Toggle("\(p.nimi) (\(p.lyhenne))", isOn: Binding(
                        get: { valitut.contains(p.lyhenne) },
                        set: { if $0 { valitut.append(p.lyhenne) } else { valitut.removeAll { $0 == p.lyhenne } } }))
                    .disabled(valitut.count == 3 && !valitut.contains(p.lyhenne))
                }
            } label: {
                HStack {
                    Text(valitut.isEmpty ? "Valitse puolueet" : valitut.joined(separator: ", "))
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .padding(12)
                .background(.quinary, in: .rect(cornerRadius: 10))
            }
            .menuActionDismissBehavior(.disabled)
        }
    }
}

private struct Ohje: View {
    let teksti: String

    var body: some View {
        Text(teksti).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

private struct VertailuTulokset: View {
    let vertailu: Vertailu
    @State private var alue: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var tekstikoko
    @Environment(\.horizontalSizeClass) private var leveys

    var body: some View {
        VStack(alignment: .leading, spacing: 16) { sisalto }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { alue = $0 }
    }

    @ViewBuilder private var sisalto: some View {
        if let ehto = vertailu.ehto {
            Text("Haku \(ehto.kuvaus). Enintään viisi parasta osumaa puoluetta kohden. Osumien määrä ei kerro puolueen kannasta.")
                .font(.footnote).foregroundStyle(.secondary)
            if tekstikoko.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 24) { sarakkeet() }
            } else if vertailu.sivut.count == 3, leveys == .compact {
                // Kolme saraketta ei mahdu luettavasti: vierekkäin, vieritys sivulle
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        sarakkeet(leveys: alue * 0.46)
                    }
                }
                .scrollClipDisabled()
            } else {
                HStack(alignment: .top, spacing: 12) { sarakkeet() }
            }
        } else {
            Ohje(teksti: "Kirjoita vähintään yksi kolmen kirjaimen sana")
        }
    }

    /// leveys nil: sarakkeet jakavat tilan tasan.
    private func sarakkeet(leveys: CGFloat? = nil) -> some View {
        ForEach(vertailu.sivut, id: \.puolue) { puolue, sivu in
            sarake(puolue, sivu, termit: vertailu.ehto?.termit ?? [])
                // Ylhäälle: mitattu korkeus voi olla rivin suurempi kuin piirretty, ja .leading keskittäisi sen
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(width: leveys, alignment: .topLeading)
        }
    }

    private func sarake(_ puolue: String, _ sivu: Tulossivu<Hakutulos>, termit: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading) {
                Text(puolue).font(.headline)
                Text("\(sivu.yhteensa.ryhmitelty) dokumenttia").font(.caption).foregroundStyle(.secondary)
            }
            if sivu.tulokset.isEmpty {
                Text("Ei osumia tässä aineistossa.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(sivu.tulokset) { t in
                NavigationLink(value: Dokumenttikohde(dokumentti: t.dokumentti, termit: termit)) { kortti(t) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func kortti(_ t: Hakutulos) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([t.dokumentti.tyypinNimi, t.dokumentti.vuosi.map(String.init)]
                .compactMap { $0 }.joined(separator: " "))
                .font(.caption).foregroundStyle(.secondary)
            Text(korostettu(t.kohta)).font(.footnote)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quinary, in: .rect(cornerRadius: 10))
    }
}

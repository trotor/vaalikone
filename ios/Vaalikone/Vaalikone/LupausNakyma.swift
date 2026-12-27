import SwiftUI
import VaalikoneData

/// Puolueen ohjelmakohdat ja saman aiheen äänestykset allekkain. Näkymä ei tulkitse, vastaavatko ne toisiaan.
struct LupausNakyma: View {
    private struct Avain: Equatable, Sendable {
        var kysely: String
        var aihe: Aihe?
        var puolue: String?
        var kausi: Vaalikausi
        var muutOhjelmat: Bool
    }

    private struct Tulos: Sendable {
        var puolueet: [String]
        var puolue: String?
        var kausi: Vaalikausi
        var aihe: Aihe?
        var ohjelmat: [Ohjelmakohdat] = []
        var aanestykset: [Puolueaani] = []
    }

    private static let aiheet = (try? Aihelista.mukana().aiheet) ?? []

    @State private var kysely = Kaynnistys.arvo("kysely") ?? ""
    @State private var aihe = aiheet.first { $0.id == Kaynnistys.arvo("aihe") } ?? aiheet.first
    @State private var puolue = Kaynnistys.arvo("puolue")
    @State private var kausi = Vaalikausi.nykyinen
    @State private var muutOhjelmat = false
    @State private var raja = 5

    private var avain: Avain {
        Avain(kysely: kysely.trimmingCharacters(in: .whitespaces), aihe: aihe, puolue: puolue, kausi: kausi,
              muutOhjelmat: muutOhjelmat)
    }

    var body: some View {
        List {
            Lataus(avain: avain, viive: .milliseconds(250)) { kanta, a -> Tulos in
                var tulos = Tulos(puolueet: try await kanta.ryhmapuolueet(a.kausi), puolue: a.puolue, kausi: a.kausi,
                                  aihe: a.kysely.isEmpty ? a.aihe : try await kanta.vapaaAihe(a.kysely))
                if let aihe = tulos.aihe, let puolue = a.puolue, tulos.puolueet.contains(puolue) {
                    tulos.ohjelmat = try await kanta.lupaukset(puolue, ehto: aihe.ohjelmahaku, kausi: a.kausi,
                                                               muutOhjelmat: a.muutOhjelmat)
                    tulos.aanestykset = try await kanta.aiheenAanestykset(puolue, ehto: aihe.aanestyshaku, kausi: a.kausi)
                }
                return tulos
            } sisalto: { tulos in
                valinnat(tulos.puolueet)
                if let aihe = tulos.aihe, let puolue = tulos.puolue, tulos.puolueet.contains(puolue) {
                    ohjelmat(tulos, aihe, puolue)
                    muutOhjelmatPuuttuvat(tulos)
                    aanestykset(tulos, aihe, puolue)
                    selitys(aihe)
                } else {
                    ContentUnavailableView(tulos.aihe == nil ? "Kirjoita aihe" : "Valitse puolue", systemImage: "text.quote",
                                           description: Text(tulos.aihe == nil
                                               ? "Haussa on oltava vähintään yksi kolmen kirjaimen sana."
                                               : "Näet ohjelman kohdat ja ryhmän äänet samasta aiheesta."))
                }
            }
        }
        .navigationTitle("Lupaus ja äänestys")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $kysely, placement: .navigationBarDrawer(displayMode: .always), prompt: "Muu aihe")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: avain) { raja = 5 }
        .onChange(of: kausi) {
            // Kaikkia aiheita ei ole mitattu molemmilta kausilta
            if aihe?.kaudet.contains(kausi) != true { aihe = Self.aiheet.first { $0.kaudet.contains(kausi) } }
        }
    }

    private func valinnat(_ puolueet: [String]) -> some View {
        Section {
            Picker("Puolue", selection: $puolue) {
                Text("Valitse").tag(String?.none)
                ForEach(puolueet, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            if kysely.isEmpty {
                Picker("Aihe", selection: $aihe) {
                    ForEach(Self.aiheet.filter { $0.kaudet.contains(kausi) }) { Text($0.nimi).tag(Aihe?.some($0)) }
                }
            } else {
                LabeledContent("Aihe", value: kysely)
            }
            Picker("Vaalikausi", selection: $kausi) {
                ForEach(Vaalikausi.allCases) { Text($0.nimi).tag($0) }
            }
            Toggle("Myös vanhemmat puolueohjelmat", isOn: $muutOhjelmat)
        }
    }

    // MARK: - Ohjelmat

    @ViewBuilder private func ohjelmat(_ tulos: Tulos, _ aihe: Aihe, _ puolue: String) -> some View {
        if tulos.ohjelmat.isEmpty {
            Section("Ohjelmassa") {
                Text("Aineistossa ei ole puolueen \(puolue) eduskuntavaaliohjelmaa vuodelta \(String(tulos.kausi.vaalivuosi)). Se ei tarkoita, ettei ohjelmaa ole.")
                    .foregroundStyle(.secondary)
            }
        }
        if tulos.ohjelmat.contains(where: \.teemaohjelma) {
            Section("Ohjelmassa") {
                Text("Aineistossa ei ole puolueen \(puolue) yleistä eduskuntavaaliohjelmaa vuodelta \(String(tulos.kausi.vaalivuosi)). Siksi tässä on kohtia sen vaalien alla julkaisemista teemaohjelmista, enintään kahdesta, joissa aihe esiintyy useimmin.")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(tulos.ohjelmat) { o in
            Section {
                OhjelmaKohdat(kohdat: o, termit: aihe.ohjelmahaku.termit)
            } header: {
                Text("Ohjelmassa \(o.ohjelma.vuosi.map(String.init) ?? "")").textCase(nil)
            }
        }
    }

    @ViewBuilder private func muutOhjelmatPuuttuvat(_ tulos: Tulos) -> some View {
        if muutOhjelmat, !tulos.ohjelmat.contains(where: { !$0.teemaohjelma && $0.ohjelma.tyyppi != Dokumenttityyppi.vaaliohjelma.rawValue }) {
            Section("Vanhemmat puolueohjelmat") {
                Text("Haku ei löytänyt kohtaa, tai ohjelmia ei ole aineistossa.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Äänestykset

    @ViewBuilder private func aanestykset(_ tulos: Tulos, _ aihe: Aihe, _ puolue: String) -> some View {
        let lopulliset = tulos.aanestykset.filter(\.aanestys.onLopullinen)
        let muut = tulos.aanestykset.filter { !$0.aanestys.onLopullinen }
        Section {
            if lopulliset.isEmpty {
                Text(muut.isEmpty
                    ? "Haku ei löytänyt äänestyksiä. Ne haetaan lain tai asian nimestä, joten kokeile sanaa, joka esiintyy lain nimessä, esimerkiksi ydinenergia."
                    : "Haku ei löytänyt lopullista äänestystä. Eduskunta hyväksyy esityksen ilman äänestystä, jos kukaan ei ehdota sen hylkäämistä.")
                    .foregroundStyle(.secondary)
            }
            ForEach(lopulliset) { rivi($0, puolue) }
        } header: {
            Text("Lopulliset äänestykset (\(lopulliset.count))").textCase(nil)
        } footer: {
            Text("Hyväksytäänkö koko esitys vai hylätäänkö se.")
        }
        if !muut.isEmpty {
            Section {
                ForEach(muut.prefix(raja)) { rivi($0, puolue) }
                if raja < muut.count {
                    Button("Näytä lisää (\((muut.count - raja).ryhmitelty) jäljellä)") { raja += 20 }
                }
            } header: {
                Text("Lausumat, vastalauseet ja muutokset (\(muut.count))").textCase(nil)
            } footer: {
                Text("Katso otsikosta, mitä jaa ja ei tarkoittavat. Jaa ei aina tarkoita asian kannattamista.")
            }
        }
    }

    @ViewBuilder private func rivi(_ a: Puolueaani, _ puolue: String) -> some View {
        let tulos = a.aanestys.tulos
        NavigationLink(value: a.aanestys) {
            AanestysRivi(aanestys: a.aanestys) {
                Aanipalkki(a.aanet, nimi: puolue)
                Text("Tyhjää \(a.aanet.tyhja), poissa \(a.aanet.poissa). Koko eduskunta: jaa \(tulos.jaa), ei \(tulos.ei).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Eduskuntalinkki(aanestys: a.aanestys).font(.footnote)
    }

    private func selitys(_ aihe: Aihe) -> some View {
        Section {
            Laskutapa(otsikko: "Näin kohdat löytyivät", teksti: "Ohjelman kohdat ja äänestykset löytyivät hakusanoilla, samoilla kaikille puolueille. Osuma ei välttämättä koske samaa asiaa, ja haku voi jättää kohtia löytymättä. Otteet ovat sanatarkkoja, mutta rivinvaihdot ja tavuviivat on poistettu. Mukana on viereinen virke, koska ohjelma voi kuvata myös muiden kantoja.\n\nOhjelmista haettiin: \(aihe.ohjelmahaku.termit.joined(separator: ", ")).\n\nÄänestysten otsikoista haettiin: \(aihe.aanestyshaku.termit.joined(separator: ", ")).")
            Laskutapa(otsikko: "Mitä näkymä ei kerro", teksti: "Sovellus ei arvioi, pitikö lupaus. Äänestys voi koskea koko lakipakettia, josta puolue kannatti vain osaa, ja hallituspuolueet äänestävät yleensä yhdessä. Ohjelmat ovat äänestyksiä vanhempia: vaaliohjelma kautta edeltäneistä vaaleista, muut ohjelmat vaalivuotta aiemmilta vuosilta. Talousarvion yksittäisiä kohtia koskevat äänestykset eivät ole mukana.")
        }
    }
}

private struct OhjelmaKohdat: View {
    let kohdat: Ohjelmakohdat
    let termit: [String]
    @State private var kaikki = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kohdat.ohjelma.otsikko).font(.subheadline.weight(.semibold))
            // Aineistossa vaaliohjelmaksi on merkitty myös vaaleihin tehty muu ohjelma, joten nimi riittää
            if kohdat.teemaohjelma || kohdat.ohjelma.tyyppi != Dokumenttityyppi.vaaliohjelma.rawValue {
                Text(kohdat.teemaohjelma ? "Teemaohjelma" : kohdat.ohjelma.tyypinNimi).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        if kohdat.otteet.isEmpty {
            Text("Haku ei löytänyt \(kohdat.teemaohjelma ? "teemaohjelmista" : "ohjelmasta") kohtaa tästä aiheesta. Se ei tarkoita, ettei puolueella ole kantaa.")
                .foregroundStyle(.secondary)
        }
        ForEach(Array(kohdat.otteet.prefix(kaikki ? .max : 3).enumerated()), id: \.offset) { _, ote in
            Text(korostettu(ote)).font(.subheadline)
        }
        if !kaikki, kohdat.otteet.count > 3 {
            Button("Näytä kaikki \(kohdat.otteet.count) kohtaa") { kaikki = true }
        }
        NavigationLink("Lue ohjelma", value: Dokumenttikohde(dokumentti: kohdat.ohjelma, termit: termit))
        if let lahde = kohdat.ohjelma.lahde {
            Link(destination: lahde) { Label("Avaa lähde", systemImage: "arrow.up.right.square") }
        }
    }
}

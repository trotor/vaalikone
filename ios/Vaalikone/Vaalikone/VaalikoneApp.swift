import SwiftUI
import VaalikoneData

@main
struct VaalikoneApp: App {
    private let lataus = Result {
        try Kanta(url: Bundle.main.url(forResource: "vaalikone-app", withExtension: "db"))
    }

    var body: some Scene {
        WindowGroup {
            switch lataus {
            case .success(let kanta):
                JuuriNakyma().environment(\.kanta, kanta)
            case .failure(let virhe):
                ContentUnavailableView("Aineisto puuttuu", systemImage: "externaldrive.badge.xmark",
                                       description: Text(virhe.localizedDescription))
            }
        }
    }
}

extension EnvironmentValues {
    /// Asetetaan aina juuressa; ilman aineistoa näkymiä ei näytetä.
    @Entry var kanta: Kanta?
}

struct JuuriNakyma: View {
    @State private var valilehti = Kaynnistys.arvo("valilehti") ?? "louhi"

    var body: some View {
        TabView(selection: $valilehti) {
            LouhiNakyma()
                .tabItem { Label("Louhi", systemImage: "chart.bar.xaxis") }
                .tag("louhi")
            HakuNakyma()
                .tabItem { Label("Haku", systemImage: "magnifyingglass") }
                .tag("haku")
            PuolueetNakyma()
                .tabItem { Label("Puolueet", systemImage: "person.3") }
                .tag("puolueet")
            AanestyksetNakyma()
                .tabItem { Label("Äänestykset", systemImage: "checkmark.rectangle.stack") }
                .tag("aanestykset")
            KyselyNakyma()
                .tabItem { Label("Kysely", systemImage: "list.bullet.clipboard") }
                .tag("kysely")
        }
    }
}

/// Käynnistysvalinnat simulaattorikokeiluun, esim. `-valilehti haku -kysely ydinvoima`.
enum Kaynnistys {
    static func arvo(_ nimi: String) -> String? {
        #if DEBUG
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "-" + nimi), i + 1 < a.count else { return nil }
        return a[i + 1]
        #else
        return nil
        #endif
    }
}

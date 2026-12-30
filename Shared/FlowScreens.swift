import SwiftUI
import ARKit
import WaypinKit

// Visitor screens, following ~/Desktop/amala-ui. Customer-facing only: no debug or console.

struct SplashView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Image("SplashBackground")
            .resizable().scaledToFill().ignoresSafeArea()
            .task {
                try? await Task.sleep(for: .seconds(1.6))
                if app.step == .splash { app.step = .language }
            }
    }
}

struct LanguageView: View {
    @Environment(AppModel.self) private var app
    @State private var open = true

    var body: some View {
        FitScroll { VStack(spacing: 0) {
            Spacer(minLength: 40)
            Image("AmalaLogo").resizable().scaledToFit().padding(.horizontal, 20)
            Text(tr("Choose your language")).font(.title.weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.5)    // shrinks to fit narrow phones and Bold Text
                .foregroundStyle(.white)    // white, on teal so it can be read
                .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity)
                .background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 24).padding(.top, 36)
            Text("ഭാഷ തിരഞ്ഞെടുക്കുക").font(.title3).foregroundStyle(.black).padding(.top, 10)

            Button { withAnimation { open.toggle() } } label: {
                HStack {
                    Text(tr("Select language")).font(.title3)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundStyle(Theme.amalaTeal)
                .padding(.horizontal, 20).frame(height: 56)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.amalaTeal, lineWidth: 1.5))
            }
            .padding(.horizontal, 24).padding(.top, 28)

            if open {
                VStack(spacing: 8) {
                    ForEach(AppLanguage.allCases) { l in
                        Button {
                            app.language = l
                            app.afterLanguage()
                        } label: {
                            Text(l.label)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .foregroundStyle(app.language == l ? .white : .black)
                                .background(app.language == l ? Theme.amalaTeal : Color(white: 0.94),
                                            in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .padding(12)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.amalaTeal.opacity(0.35)))
                .shadow(color: .black.opacity(0.08), radius: 6)
                .padding(.horizontal, 30).padding(.top, 10)
            }
            Spacer(minLength: 20)
            Link(destination: URL(string: "https://immersiveskillsacademy.com/privacy-policy")!) {
                Text(tr("Privacy Policy")).font(.footnote).underline().foregroundStyle(Theme.amalaTeal)
                    .padding(.horizontal, 20).frame(minHeight: 44).contentShape(Rectangle())
            }
            .padding(.bottom, 24)    // clear of the build number
        } }
        .buttonStyle(.plain)
        .background(Color.white.ignoresSafeArea())
    }
}

/// A title in navy with its last word in teal ("Scan the **Environment**"), in any language.
struct TwoToneTitle: View {
    let text: String

    var body: some View {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        if let last = words.last, words.count > 1 {
            (Text(words.dropLast().joined(separator: " ") + " ").foregroundStyle(Theme.navy)
                + Text(String(last)).foregroundStyle(Theme.amalaTeal))
                .multilineTextAlignment(.center)
        } else {
            Text(text).foregroundStyle(Theme.amalaTeal)
        }
    }
}

/// "Scan the Environment" + Start.
struct GuideView: View {
    @Environment(AppModel.self) private var app
    @State private var unsupported = false

    var body: some View {
        ZStack {
            FitScroll { VStack(spacing: 28) {
                Spacer()
                Image(systemName: "camera.viewfinder").font(.system(size: 96)).foregroundStyle(Theme.amalaTeal)
                TwoToneTitle(text: tr("Scan the Environment")).font(.largeTitle.bold()).padding(.horizontal, 24)
                Text(tr("Point your phone at the walls and corridor and move it slowly. This finds where you are."))
                    .multilineTextAlignment(.center).foregroundStyle(.black).padding(.horizontal, 36)
                Button {
                    if ARWorldTrackingConfiguration.isSupported { app.step = .safety } else { unsupported = true }
                } label: {
                    Text(tr("Start")).font(.title2.bold()).frame(width: 220, height: 56)
                        .foregroundStyle(.white).background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 10))
                        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                }
                .padding(.top, 8)
                Spacer()
            } }
            if unsupported { DeviceNotCompatibleCard { unsupported = false } }
        }
        .buttonStyle(.plain)
        .background { Image("WaveBackground").resizable().scaledToFill().ignoresSafeArea().opacity(0.9) }
    }
}

/// "Safety First": before the AR camera opens.
struct SafetyView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 18) {
                Spacer(minLength: 40)
                Image("SafetyArt").resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 40))
                    .padding(.horizontal, 8)
                Spacer(minLength: 10)
                TwoToneTitle(text: tr("Safety First")).font(.largeTitle.bold())
                Text(tr("Stay alert and be aware of your surroundings while using AR in the hospital."))
                    .font(.title3).foregroundStyle(.black).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button { app.step = .locating } label: {
                        Text(tr("Next")).font(.title3.weight(.medium)).foregroundStyle(Theme.amalaTeal)
                            .frame(width: 150, height: 52).background(.white, in: RoundedRectangle(cornerRadius: 8))
                            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                    }
                }
                .padding(.bottom, 28)
            }
            .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .background { Image("WaveBackground").resizable().scaledToFill().ignoresSafeArea() }
    }
}

/// "Location Found / You're ready to navigate." over the camera, then the Go to screen.
struct FoundView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            ARCameraView().ignoresSafeArea()
            VStack(spacing: 10) {
                Image(systemName: "mappin.circle").font(.system(size: 64)).foregroundStyle(Theme.amalaTeal)
                Text(tr("Location Found")).font(.title2)
                Text(tr("You're ready to navigate.")).font(.title3)
                if let name = app.hereName {
                    Text(app.hereFloor.map { "Near \(name) · Floor \($0)" } ?? "Near \(name)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .padding(28).frame(maxWidth: 330)
            .background(.white, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.amalaTeal, lineWidth: 2))
        }
        .task {
            try? await Task.sleep(for: .seconds(2))
            if app.step == .found { app.step = .goTo }
        }
    }
}

/// "Where would you like to go?": camera on top, search with mic, Frequently Used, All Destinations.
struct GoToView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var picked: Destination?
    @State private var voice = VoiceSearch()

    private static let frequent = ["pharmacy", "laboratory", "administrative office"]

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    ARCameraView()
                    HStack {
                        Button { app.step = .guide } label: {
                            Image(systemName: "chevron.left").font(.title2.bold()).foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                        }
                        Spacer()
                        languageMenu
                    }
                    .padding(.horizontal, 12).padding(.top, geo.safeAreaInsets.top + 4)
                }
                .frame(height: geo.size.height * 0.30)
                .clipped()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(tr("Where would you like to go?")).font(.title2.weight(.medium)).padding(.top, 22)
                        searchBar
                        if let error = app.loadError {
                            Text(error).foregroundStyle(.secondary)
                            Button("Try again") { Task { await app.load() } }.buttonStyle(.borderless)
                        }
                        if query.isEmpty, !frequent.isEmpty {
                            section(tr("Frequently Used"), icon: "clock")
                            ForEach(frequent) { d in card(d, pale: true) }
                        }
                        section(tr("All Destinations"), icon: "square.grid.2x2")
                        ForEach(shown) { d in card(d, pale: false) }
                        if app.loading && app.destinations.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                    }
                    .padding(.horizontal, 18).padding(.bottom, 30)
                }
                .background(Theme.page)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
                .offset(y: -18)
            }
            .ignoresSafeArea(edges: .top)
        }
        .buttonStyle(.plain)
        .background(Theme.page.ignoresSafeArea())
        .task { if app.destinations.isEmpty { await app.load() } }
        .sheet(item: $picked) { d in
            DestinationSheet(destination: d) {
                app.destination = d
                picked = nil
                app.step = .navigating
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .bottom) {
            if voice.active { VoicePanel(voice: voice).transition(.move(edge: .bottom)) }
        }
        .animation(.easeInOut(duration: 0.2), value: voice.active)
    }

    private var languageMenu: some View {
        Menu {
            ForEach(AppLanguage.allCases) { l in
                Button(l.label) { app.language = l }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "character.bubble").font(.title3)
                Image(systemName: "chevron.down").font(.footnote.bold())
            }
            .foregroundStyle(Theme.amalaTeal).padding(.horizontal, 10).frame(height: 40)
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(Theme.amalaTeal)
            TextField(tr("Search destination..."), text: $query).font(.title3)
            Button {
                voice.begin(language: app.language, destinations: app.destinations) { picked = $0 }
            } label: {
                Image(systemName: "mic").font(.title2).foregroundStyle(Theme.amalaTeal)
            }
            .accessibilityLabel("Speak your destination")
        }
        .padding(.horizontal, 16).frame(height: 58)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
    }

    private func section(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.title3.weight(.medium)).foregroundStyle(.primary)
            .labelStyle(TealIconLabel()).padding(.top, 6)
    }

    private func card(_ d: Destination, pale: Bool) -> some View {
        Button { picked = d } label: {
            HStack(spacing: 16) {
                Image(systemName: Self.icon(for: d)).font(.title2).foregroundStyle(Theme.amalaTeal)
                    .frame(width: 54, height: 54).background(.white.opacity(pale ? 1 : 0.6), in: RoundedRectangle(cornerRadius: 6))
                Text(d.name).font(.title3).foregroundStyle(.primary).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(8).frame(maxWidth: .infinity)
            .background(pale ? Theme.paleTeal : Color.white, in: RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
        }
    }

    private var frequent: [Destination] {
        Self.frequent.compactMap { n in app.destinations.first { $0.name.localizedCaseInsensitiveContains(n) } }
    }

    private var shown: [Destination] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? app.destinations : app.destinations.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private static func icon(for d: Destination) -> String {
        let n = d.name.lowercased()
        if n.contains("pharmacy") { return "pills" }
        if n.contains("lab") { return "testtube.2" }
        return "cross.case"
    }
}

private struct TealIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.font(.title2).foregroundStyle(Theme.amalaTeal)
            configuration.title
        }
    }
}

/// Figma "Start Navigation Screen" (Directions): from, to, Start 3D Navigation.
/// The lift / stairs / same-floor choices and the detailed route list come once the server
/// profiles and turn instructions are wired in.
struct DestinationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    let destination: Destination
    var onStart: () -> Void

    /// The detailed route (Figma "Detailed route"): asked from the server for the visitor's place now.
    @State private var steps: [RouteStep] = []
    @State private var totalM: Double?

    /// The destination is on the floor you are on now (from the position found at the start).
    private var sameFloor: Bool { destination.floorNumber != nil && destination.floorNumber == app.hereFloor }

    var body: some View {
        // The header and the Start button stay in place and the middle scrolls: on a half-height sheet the
        // content is taller than the sheet, which used to push the close button off the top.
        VStack(spacing: 12) {
            ZStack {
                Text(tr("Directions")).font(.title3.weight(.medium)).padding(.horizontal, 44)
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.title3).foregroundStyle(.primary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(tr("Close"))
                }
            }
            .padding(.horizontal, 6).frame(minHeight: 52)
            .background(.white, in: RoundedRectangle(cornerRadius: 6))
            if !NetworkStatus.shared.online { NoInternetBar() }

            ScrollView { VStack(spacing: 16) {

            HStack(alignment: .center, spacing: 10) {
                VStack(spacing: 14) {
                    row(icon: "flag", text: app.hereName ?? tr("Where you are"))
                    row(icon: "mappin.and.ellipse", text: destination.name)
                }
                VStack(spacing: 4) {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.amalaTeal)
                    Image(systemName: "ellipsis").rotationEffect(.degrees(90)).foregroundStyle(.secondary)
                    Image(systemName: "mappin.circle").foregroundStyle(Theme.amalaTeal)
                }
            }
            if let f = destination.floorNumber {
                Label("Floor \(f)", systemImage: "building.2").foregroundStyle(.secondary)
            }
            // Route choice. On your own floor there is nothing to choose: "Same Floor Route" (the plain
            // walk). To another floor the server has two profiles: "default" (lifts and stairs) and
            // "step-free" (no stairs or escalators, so lifts). "Lift" is the step-free route; tap it again
            // for any route. "Stairs only" needs a profile on the server first, so it is not offered yet.
            if sameFloor {
                HStack(spacing: 14) {
                    Image(systemName: "figure.walk").font(.title).foregroundStyle(.black)
                    Text(tr("Same Floor Route")).font(.title3)
                    Spacer(minLength: 0)
                }
                .padding(12).frame(maxWidth: .infinity)
                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                .onAppear { app.stepFree = false }
            } else {
            Button { app.stepFree.toggle() } label: {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.up.arrow.down.square.fill").font(.title).foregroundStyle(Theme.amalaTeal)
                    Text(tr("Lift")).font(.title3)
                    Spacer(minLength: 0)
                    if app.stepFree { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.amalaTeal) }
                }
                .foregroundStyle(.primary).padding(12).frame(maxWidth: .infinity)
                .background(app.stepFree ? Theme.paleTeal : Color.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(app.stepFree ? Theme.amalaTeal : .clear, lineWidth: 2))
                .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
            }
            .accessibilityLabel("Lift, step-free route")
            .accessibilityAddTraits(app.stepFree ? .isSelected : [])
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tr("Detailed route")).font(.title3.weight(.medium))
                        Spacer()
                        if let t = totalM { Text("\(Int(t.rounded())) m").foregroundStyle(.secondary) }
                    }
                    stepRow(RouteStep(icon: .walk, text: tr("Start at {name}", ["name": app.hereName ?? tr("Where you are")])), start: true)
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in stepRow(s) }
                }
            }
            }.padding(.vertical, 4) }
            .scrollBounceBehavior(.basedOnSize)

            Button(action: onStart) {
                Label(tr("Start 3D Navigation"), systemImage: "location.north.line")
                    .font(.title2).frame(maxWidth: .infinity).padding(.vertical, 16)
                    .foregroundStyle(.white).background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.bottom, 16).padding(.top, 24)    // below the grabber
        .background(Theme.page.ignoresSafeArea())
        .task(id: app.stepFree) { await loadSteps() }
    }

    private func stepRow(_ s: RouteStep, start: Bool = false) -> some View {
        let symbol: String
        switch s.icon {
        case .walk: symbol = start ? "flag" : "figure.walk"
        case .left: symbol = "arrow.turn.up.left"
        case .right: symbol = "arrow.turn.up.right"
        case .lift: symbol = "arrow.up.arrow.down"
        case .stairs: symbol = "figure.stairs"
        case .arrive: symbol = "mappin.and.ellipse"
        }
        return HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Theme.amalaTeal).frame(width: 30)
            Text(s.text).font(.body).foregroundStyle(s.icon == .walk && !start ? Theme.amalaTeal : .primary)
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(start ? Color(white: 0.93) : .white, in: RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    }

    /// The whole route from where the phone is now, from the server, as steps. Needs the position found
    /// at the start; without it the list is simply not shown.
    private func loadSteps() async {
        guard let fix = app.arFix, fix.isValid, let frame = ARHost.shared.view.session.currentFrame else {
            steps = []
            return
        }
        let pos = ArAlign.mapPoint(arMatrix(frame.camera.transform).translation, arFromMap: fix.arFromMap)
        do {
            let route = try await WaypinAPI().route(fromMap: Vec3d(pos.x, pos.y, pos.z - Routes.phoneHeight),
                                                    destination: destination.key, vpsMap: fix.vpsMap, profile: app.routeProfile)
            let floors = fix.buildings.first { $0.vpsMap == fix.vpsMap }?.floors ?? []
            steps = Guide.steps(route.ahead(of: pos), destination: destination.name) {
                LevelChanges.floorNumber(atZ: $0, floors: floors) ?? 1
            }
            totalM = route.totalM
        } catch {
            steps = []
        }
    }

    private func row(icon: String, text: String) -> some View {
        HStack(spacing: 18) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.amalaTeal)
                .frame(width: 44, height: 44).background(Theme.paleTeal)
            Text(text).font(.title3)
            Spacer(minLength: 0)
        }
        .padding(8).frame(maxWidth: .infinity)
        .background(.white, in: RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
    }
}

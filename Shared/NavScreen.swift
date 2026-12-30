import SwiftUI
import WaypinKit

/// Name card above the destination pin (Figma "Destination screen").
struct MarkerCard: View {
    let name: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "mappin.and.ellipse").font(.title2).foregroundStyle(Theme.amalaTeal)
            Text(name).font(.title3).foregroundStyle(.black)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Color(red: 0.91, green: 0.96, blue: 0.98), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// Navigation screen (Figma "Navigation Screen"): AR camera with the route, side buttons,
/// the round arrow, and the destination bar with the distance left.
struct NavView: View {
    @Environment(AppModel.self) private var app
    @State private var model: NavModel

    init(destination: Destination, fix: ArFix?, profile: String, language: AppLanguage) {
        _model = State(initialValue: NavModel(destination: destination, start: fix, profile: profile, language: language))
    }

    #if DEBUG
    /// For ScreenPreviews.swift: a screen in a state set by hand.
    init(preview model: NavModel) { _model = State(initialValue: model) }
    #endif

    var body: some View {
        ZStack {
            ArNavView(model: model, route: model.routeAR, version: model.routeVersion,
                      destinationName: model.destination.name, showMarker: model.markerVisible).ignoresSafeArea()

            if let change = model.pending, model.phase == .navigating {
                Color.black.opacity(0.35).ignoresSafeArea()
                LevelChangeCard(change: change) { model.reached(change) }
            } else if model.phase == .arrived {
                ArrivedCard(name: model.destination.name,
                            again: { model.retry() }, done: { app.step = .goTo })
            } else {
                VStack(spacing: 0) {
                    if !NetworkStatus.shared.online { NoInternetBar().padding(.top, 8) }
                    if model.phase != .navigating { statusCard }
                    if model.phase == .navigating, let turn = model.turn { TurnPill(banner: turn).padding(.top, 64) }
                    Spacer()
                    sideButtons
                    compass
                    destinationBar
                }
            }
        }
        .buttonStyle(.plain)
        .task {
            model.onAlign = { a in app.refreshFix(a) }
            await model.prepare(poster: app.poster)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if model.phase == .finding { ProgressView() }
                Text(model.banner).font(.title3.weight(.semibold))
                Spacer(minLength: 0)
            }
            Text(model.detail).font(.subheadline).foregroundStyle(.secondary)
            if model.phase == .failed {
                Button("Try again") { model.retry() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12).padding(.top, 8)
    }

    /// Sound on/off, change destination.
    private var sideButtons: some View {
        HStack {
            Spacer()
            VStack(spacing: 14) {
                Button { model.voiceOn.toggle() } label: {
                    Image(systemName: model.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.title2).foregroundStyle(Theme.amalaTeal)
                        .frame(width: 52, height: 52).background(.white, in: Circle())
                }
                .accessibilityLabel(model.voiceOn ? "Turn voice off" : "Turn voice on")
                Button { app.step = .goTo } label: {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 2))
                }
                .accessibilityLabel(tr("Choose another place"))
            }
            .padding(.trailing, 14)
        }
        .padding(.bottom, 10)
    }

    /// The round arrow: where the route goes next, against where the phone points.
    private var compass: some View {
        Image(systemName: "location.north.fill")
            .font(.system(size: 54)).foregroundStyle(.white)
            .rotationEffect(.radians(model.turnAngle))
            .animation(.easeOut(duration: 0.2), value: model.turnAngle)
            .frame(width: 112, height: 112)
            .background(Theme.amalaTeal, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 3).padding(6))
            .padding(.bottom, 14)
            .opacity(model.phase == .navigating ? 1 : 0)
    }

    /// Teal bar: place, "N m to go" chip with a close button, progress line.
    private var destinationBar: some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(spacing: 8) {
                if let left = model.metresLeft {
                    Text(tr("{m}m to go", ["m": String(format: "%.1f", left)])).font(.footnote)
                }
                Button { app.step = .goTo } label: { 
                    Image(systemName: "xmark").font(.caption.bold()).frame(width: 20, height: 20)
                        .contentShape(Rectangle().inset(by: -12))    // a 44 pt touch area, same look
                }
                    .accessibilityLabel(tr("Stop navigation"))
            }
            .foregroundStyle(.black).padding(.horizontal, 12).padding(.vertical, 6)
            .background(.white.opacity(0.9), in: UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
            .padding(.trailing, 14)
            VStack(spacing: 0) {
                HStack(spacing: 18) {
                    Image(systemName: "cross.case").font(.title).foregroundStyle(Theme.amalaTeal)
                        .frame(width: 52, height: 52).background(.white, in: RoundedRectangle(cornerRadius: 6))
                    Text(model.destination.name).font(.title2).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 16)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.5))
                        Rectangle().fill(.white).frame(width: g.size.width * model.progress)
                    }
                }
                .frame(height: 4)
            }
            .background(Theme.amalaTeal)
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

/// The turn banner (Figma "ar screen"): dark rounded bar, "3 m, then turn right".
struct TurnPill: View {
    @Environment(AppModel.self) private var app
    let banner: GuideBanner

    /// In English the banner's own text ("3 m, then turn right"); in another language the voice line for
    /// the manoeuvre (voice.json), with the distance in front.
    private var text: String {
        let lang = app.language.guidanceLang
        guard lang != .en, let key = banner.key, let line = GuidanceText.speak(lang, key: key, params: banner.params) else { return banner.text }
        return banner.metres > 1 ? "\(banner.metres) m · \(line)" : line
    }

    private var symbol: String {
        switch banner.icon {
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        case .lift: "arrow.up.arrow.down"
        case .stairs: "figure.stairs"
        case .arrive: "mappin.circle"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2.weight(.semibold))
            Text(text).font(.title3).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }
}

/// Figma "Navigation Success Screen".
struct ArrivedCard: View {
    let name: String
    var again: () -> Void
    var done: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "mappin.circle").font(.system(size: 84)).foregroundStyle(Theme.amalaTeal)
            Text(tr("You've Reached Your Destination")).font(.title.weight(.medium)).multilineTextAlignment(.center)
            HStack(spacing: 18) {
                Image(systemName: "mappin.and.ellipse").font(.title2).foregroundStyle(Theme.amalaTeal)
                Text(name).font(.title3)
                Spacer(minLength: 0)
            }
            .padding(14).background(Color(red: 0.91, green: 0.96, blue: 0.98), in: RoundedRectangle(cornerRadius: 4))
            HStack(spacing: 12) {
                Button(action: again) {
                    Label(tr("Navigate Again"), systemImage: "location").lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color(red: 0.91, green: 0.96, blue: 0.98), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.amalaTeal))
                }
                Button(action: done) {
                    Label(tr("Done"), systemImage: "checkmark.circle").lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(.white, in: RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                }
            }
            .foregroundStyle(.black)
        }
        .padding(22).frame(maxWidth: 340)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.amalaTeal, lineWidth: 3))
        .padding(.horizontal, 20)
    }
}

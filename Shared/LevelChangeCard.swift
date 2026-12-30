import SwiftUI
import WaypinKit

/// Figma "Lift Pop Up Notification" / "Stairs Pop Up Notification": which way, to which floor,
/// which way to turn on getting off, and Reached.
struct LevelChangeCard: View {
    let change: LevelChange
    var reached: () -> Void

    private var isLift: Bool { change.kind == "lift" }

    private var what: String {
        switch change.kind {
        case "lift": "the lift"
        case "escalator": "the escalator"
        case "ramp": "the ramp"
        default: "the Staircase"
        }
    }

    @Environment(AppModel.self) private var app

    /// English: "Take the lift up to the **First Floor**." In another language the voice line of the
    /// manoeuvre (voice.json: "Take the lift up to floor two."), which carries the floor in that language.
    @ViewBuilder private var title: some View {
        let lang = app.language.guidanceLang
        if lang != .en, let floor = change.toFloor,
           let line = GuidanceText.speak(lang, key: voiceKey, params: SayParams(floor: floor)) {
            Text(line)
        } else {
            (Text("Take \(what) \(change.up ? "up" : "down")" + (change.toFloor == nil ? "" : " to the "))
                + Text(change.toFloor.map(LevelChanges.floorName) ?? "").foregroundStyle(Theme.amalaTeal)
                + Text("."))
        }
    }

    private var voiceKey: String {
        if isLift { return change.up ? "Take the lift up to floor {floor}" : "Take the lift down to floor {floor}" }
        return change.up ? "Climb the stairs to floor {floor}" : "Go down the stairs to floor {floor}"
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(isLift ? "LiftArt" : "StairsArt").resizable().scaledToFit().frame(maxHeight: 190)
            title.font(.title2).multilineTextAlignment(.center)
            if let turn = change.exitTurn {
                HStack(spacing: 14) {
                    Image(systemName: icon(for: turn)).font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Theme.amalaTeal)
                    Text(tr(text(for: turn))).font(.body).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color(red: 0.91, green: 0.96, blue: 0.98), in: RoundedRectangle(cornerRadius: 4))
            }
            Button(action: reached) {
                Text(tr("Reached")).font(.title2.bold()).foregroundStyle(.white)
                    .frame(width: 220, height: 56).background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
        }
        .buttonStyle(.plain)
        .padding(22).frame(maxWidth: 360)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.amalaTeal, lineWidth: 3))
        .padding(.horizontal, 18)
    }

    private func icon(for t: ExitTurn) -> String {
        switch t {
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        case .straight: "arrow.up"
        case .back: "arrow.uturn.down"
        }
    }

    private func text(for t: ExitTurn) -> String {
        let leave = isLift ? "step out of the lift" : "reach the top"
        let leaveDown = isLift ? "step out of the lift" : "reach the bottom"
        let when = change.up ? leave : leaveDown
        switch t {
        case .left: return "When you \(when), turn left."
        case .right: return "When you \(when), turn right."
        case .straight: return "When you \(when), keep going straight."
        case .back: return "When you \(when), turn around."
        }
    }
}

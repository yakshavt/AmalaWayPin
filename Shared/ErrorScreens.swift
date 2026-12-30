import SwiftUI

/// Figma "Error Page": "Location Not Found / We couldn't determine your current location. / Try Again".
/// `message` replaces the second line when something specific went wrong (no network, no maps).
struct LocationNotFoundView: View {
    var message: String?
    var retry: () -> Void

    var body: some View {
        FitScroll { VStack(spacing: 22) {
            Spacer()
            Image(systemName: "mappin.circle")
                .font(.system(size: 150, weight: .thin))
                .foregroundStyle(Color(red: 0.93, green: 0.44, blue: 0.44))
                .overlay { Image(systemName: "exclamationmark").font(.system(size: 64, weight: .bold))
                    .foregroundStyle(Color(red: 0.93, green: 0.44, blue: 0.44)).offset(y: -8) }
            Text(tr("Location Not Found")).font(.largeTitle.weight(.medium)).padding(.top, 26)
            Text(message ?? tr("We couldn't determine your current location."))
                .font(.title3).foregroundStyle(.black).multilineTextAlignment(.center).padding(.horizontal, 40)
            Button(action: retry) {
                Label(tr("Try Again"), systemImage: "arrow.clockwise")
                    .font(.title2).frame(width: 240, height: 56).foregroundStyle(.white)
                    .background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
            .padding(.top, 14)
            Spacer()
            Spacer()
        } }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page.ignoresSafeArea())
    }
}

/// Figma "Name Board screen" dialog: "Device Not Compatible. / Your device doesn't support AR navigation."
/// Shown instead of going on when ARKit world tracking is not available. There is no 2D fallback.
struct DeviceNotCompatibleCard: View {
    var ok: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "iphone.slash").font(.system(size: 80, weight: .light)).foregroundStyle(.black)
                    .padding(.top, 6)
                Text(tr("Device Not Compatible")).font(.title.weight(.medium)).foregroundStyle(Theme.amalaTeal)
                Text(tr("Your device doesn't support AR navigation. Please try a compatible iOS or Android device."))
                    .font(.body).multilineTextAlignment(.center)
                Button(action: ok) {
                    Text(tr("OK")).font(.title2.bold()).foregroundStyle(.white)
                        .frame(width: 200, height: 54).background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(.top, 6)
            }
            .buttonStyle(.plain)
            .padding(24).frame(maxWidth: 340)
            .background(.white, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.amalaTeal, lineWidth: 3))
            .padding(.horizontal, 20)
        }
    }
}

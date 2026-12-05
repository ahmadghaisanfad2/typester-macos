import SwiftUI
import AppKit
import TypesterCore

/// Ways to support Alir, driven entirely by `DonationConfig`: anything not
/// configured yet is hidden or shown as a calm placeholder.
struct SupportPane: View {
    /// Loaded once per launch; drop `Assets/donate-qris.png` in to fill it.
    private static let qrisImage = AssetLoader.loadImage(named: DonationConfig.qrisResourceName + ".png")

    private struct DonationLink: Identifiable {
        let title: String
        let systemImage: String
        let url: URL
        var id: String { title }
    }

    private var links: [DonationLink] {
        [
            DonationConfig.githubSponsorsURL.map { DonationLink(title: "GitHub Sponsors", systemImage: "heart", url: $0) },
            DonationConfig.kofiURL.map { DonationLink(title: "Ko-fi", systemImage: "cup.and.saucer.fill", url: $0) },
            DonationConfig.saweriaURL.map { DonationLink(title: "Saweria", systemImage: "gift.fill", url: $0) },
            DonationConfig.trakteerURL.map { DonationLink(title: "Trakteer", systemImage: "fork.knife", url: $0) }
        ].compactMap { $0 }
    }

    var body: some View {
        SettingsGroup(anchor: .supportAbout) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemImage: "heart.fill", style: .filled(Codex.Tile.pink), size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Alir is free and open source")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Codex.text)
                    Text("No subscription and no account — you only pay your speech provider. Donations keep Alir maintained: new providers, fixes, and updates for every macOS release. Terima kasih!")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Codex.Metrics.rowInset + 2)
        }

        SettingsGroup(
            "From Indonesia",
            footer: "QRIS works with every Indonesian e-wallet and mobile banking app.",
            anchor: .donateQRIS
        ) {
            HStack(alignment: .center, spacing: 20) {
                VStack(spacing: 8) {
                    qrisTile
                    if let merchant = DonationConfig.qrisMerchantName {
                        VStack(spacing: 2) {
                            Text(merchant)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Codex.text)
                                .textSelection(.enabled)
                            Text("GoPay Merchant · QRIS")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Codex.textSecondary)
                        }
                        .multilineTextAlignment(.center)
                        .accessibilityElement(children: .combine)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Label {
                        Text("Scan with GoPay, OVO, DANA, ShopeePay or any banking app (QRIS)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Codex.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "qrcode.viewfinder")
                            .foregroundStyle(Codex.Tile.pink)
                    }

                    Text("Open your app, choose Scan or Pay, point it at the code and enter any amount.")
                        .font(.system(size: 12))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Codex.Metrics.rowInset + 2)
        }

        SettingsGroup("From anywhere", anchor: .donateLinks) {
            if links.isEmpty {
                SettingsCardContent {
                    Text("More ways to support are coming.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Codex.textTertiary)
                }
            } else {
                ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                    SettingsNavigationRow(
                        title: link.title,
                        systemImage: link.systemImage,
                        isExternal: true,
                        showsDivider: index < links.count - 1
                    ) {
                        NSWorkspace.shared.open(link.url)
                    }
                }
            }
        }
    }

    /// The QR code as-is on a white tile in both appearances (scanners need
    /// the contrast; the image already carries its quiet zone), or a dashed
    /// placeholder when the image is missing.
    @ViewBuilder
    private var qrisTile: some View {
        let side: CGFloat = 232
        if let image = Self.qrisImage {
            // High-quality downsampling of the 1024px source keeps module
            // edges even; nearest-neighbour would drop rows unevenly.
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: side - 12, height: side - 12)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                )
                .overlay(HairlineBorder(cornerRadius: 14, color: Codex.cardBorder))
                .accessibilityLabel(DonationConfig.qrisMerchantName.map { "QRIS donation code for \($0)" } ?? "QRIS donation code")
        } else {
            VStack(spacing: 8) {
                Image(systemName: "qrcode")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Codex.textTertiary)
                Text("QRIS code coming soon")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Codex.textSecondary)
            }
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Codex.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Codex.keycapEdge, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            )
            .accessibilityElement(children: .combine)
        }
    }
}

import SwiftUI
import os

private let gridLog = Logger(subsystem: "works.rainn.tilecam", category: "TileGrid")

struct TileGridView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        GeometryReader { geo in
            let streams = appState.selectedStreams.uniqued()

            if streams.isEmpty {
                // Empty state — context-aware
                VStack(spacing: 12) {
                    if !appState.isConnected && !appState.serverURL.isEmpty {
                        // Server unreachable
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 36))
                            .foregroundStyle(.red)
                            .phaseAnimator([false, true]) { content, phase in
                                content.opacity(phase ? 0.45 : 0.3)
                            } animation: { _ in .easeInOut(duration: 2.0) }
                        Text("Cannot reach server")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.4))
                        Text(appState.serverURL)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.2))

                        Button {
                            Task { await appState.refreshStreams() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise")
                                Text("Retry")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.7))
                        }
                        .liquidGlassToken()
                        .padding(.top, 4)
                        .accessibilityLabel("Retry server connection")
                    } else if appState.availableStreams.isEmpty {
                        // Connected but no streams available
                        Image(systemName: "video.slash")
                            .font(.system(size: 36))
                            .foregroundStyle(.white)
                            .phaseAnimator([false, true]) { content, phase in
                                content.opacity(phase ? 0.25 : 0.15)
                            } animation: { _ in .easeInOut(duration: 3.0) }
                        Text("No streams available")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.3))
                    } else {
                        // Streams available, none selected
                        Image(systemName: "hand.tap")
                            .font(.system(size: 36))
                            .foregroundStyle(.white)
                            .phaseAnimator([false, true]) { content, phase in
                                content.opacity(phase ? 0.25 : 0.15)
                            } animation: { _ in .easeInOut(duration: 3.0) }
                        Text("Select a stream below")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.3))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            } else if let service = appState.go2rtcService {
                let layout = tileLayout(count: streams.count, size: geo.size)

                let _ = gridLog.info("grid body size=\(Int(geo.size.width))x\(Int(geo.size.height)) tiles=\(streams.count)")
                TileGridLayout(columns: layout.columns, tileHeight: layout.tileHeight, spacing: 2) {
                    ForEach(streams) { stream in
                        StreamTileView(
                            stream: stream,
                            service: service
                        )
                        .id(stream.id)
                        .frame(height: layout.tileHeight)
                        .contentShape(Rectangle())
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .transition(.opacity.animation(.easeIn(duration: 0.2)))
                    }
                }
                .animation(.smooth(duration: 0.3), value: streams.map(\.id))
                .padding(2)
            }
        }
    }

    struct TileLayout {
        let columns: Int
        let tileHeight: CGFloat
    }

    func tileLayout(count: Int, size: CGSize) -> TileLayout {
        let isLandscape = size.width > size.height

        let columns: Int
        switch count {
        case 0:
            columns = 1
        case 1:
            columns = 1
        case 2:
            columns = isLandscape ? 2 : 1
        case 3, 4:
            columns = 2
        case 5, 6:
            columns = isLandscape ? 3 : 2
        case 7...9:
            columns = 3
        default:
            columns = isLandscape ? 4 : 3
        }

        let rows = max(1, Int(ceil(Double(count) / Double(columns))))
        let totalSpacing = CGFloat(rows - 1) * 4 + 8
        let tileHeight = max(100, (size.height - totalSpacing) / CGFloat(rows))

        return TileLayout(columns: columns, tileHeight: tileHeight)
    }
}

/// Lays the tiles out in rows of `columns`, left to right, each `tileHeight` tall,
/// like the LazyVGrid it replaces. Not lazy: every tile is an ordinary view that
/// is built once and redraws like any other. All tiles are on screen at once, so
/// laziness never saved anything.
struct TileGridLayout: Layout {
    var columns: Int
    var tileHeight: CGFloat
    var spacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = max(1, Int(ceil(Double(subviews.count) / Double(max(1, columns)))))
        return CGSize(
            width: proposal.width ?? 0,
            height: CGFloat(rows) * tileHeight + CGFloat(rows - 1) * spacing
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cols = max(1, columns)
        let width = max(0, (bounds.width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        for (index, subview) in subviews.enumerated() {
            let row = index / cols
            let col = index % cols
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(col) * (width + spacing),
                    y: bounds.minY + CGFloat(row) * (tileHeight + spacing)
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: tileHeight)
            )
        }
    }
}

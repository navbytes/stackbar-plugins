import StackbarKit
import Foundation

extension Music {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private func fullBleedBackdrop(blur: Double, @ViewBuilder content: () -> ViewContent) -> some StackbarView {
        ZStack {
            Rectangle().fill(theme.vivid)
            if let imageURL = cover(track) {
                Image(url: imageURL).blur(blur).opacity(0.9)
            }
            content()
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        fullBleedBackdrop(blur: 28) {
            VStack(spacing: Space.xs) {
                HStack(alignment: .center) {
                    artwork(track, size: 46)
                    Spacer(minLength: 0)
                    IconButton(track?.playing == true ? "pause.fill" : "play.fill", label: track?.playing == true ? "Pause" : "Play",
                               prominence: .onMedia, size: 30, key: "widget-small-playpause") { try await self.tell("playpause") }
                }
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    if let track {
                        Text(Self.clipped(track.name, 18)).typography(.headline)
                        if !track.artist.isEmpty { Text(Self.clipped(track.artist, 20)).typography(.caption).opacity(0.85) }
                    } else {
                        Text("Nothing playing").typography(.headline)
                    }
                }
                .frame(fillWidth: true, alignment: .leading)
                if let track, track.playing, track.duration > 0 {
                    ProgressBar(timing: timing(track)).foreground(.onMedia)
                }
            }
            .foreground(.onMedia)
            .padding(Space.m + 2)
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
            .background(.scrim)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        fullBleedBackdrop(blur: 30) {
            VStack(spacing: Space.m) {
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: Space.m) {
                    artwork(track, size: 74)
                    VStack(spacing: 2) {
                        if let track {
                            liveMark(track)
                            Text(Self.clipped(track.name, 26)).typography(Typography(size: 15, weight: .bold))
                            if !track.artist.isEmpty { Text(Self.clipped(track.artist, 28)).typography(.caption).opacity(0.9) }
                            if !track.album.isEmpty { Text(Self.clipped(track.album, 28)).typography(Typography(size: 10)).opacity(0.7) }
                        } else {
                            Text("Nothing playing").typography(.headline)
                            Text("Press play to start").typography(.caption).opacity(0.75)
                        }
                    }
                    .frame(fillWidth: true, alignment: .leading)
                    HStack(spacing: Space.xs) {
                        IconButton(track?.playing == true ? "pause.fill" : "play.fill", label: track?.playing == true ? "Pause" : "Play",
                                   prominence: .onMedia, size: 32, key: "widget-playpause") { try await self.tell("playpause") }
                        IconButton("forward.fill", label: "Next", prominence: .onMedia, size: 30, key: "widget-next") { try await self.tell("next track") }
                    }
                }
                Spacer(minLength: 0)
                if let track, track.playing, track.duration > 0 {
                    ProgressBar(timing: timing(track)).foreground(.onMedia)
                }
            }
            .foreground(.onMedia)
            .padding(Space.l)
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
            .background(.scrim)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        fullBleedBackdrop(blur: 36) {
            VStack(alignment: .center, spacing: Space.m) {
                Spacer(minLength: 0)
                artwork(track, size: 112)
                VStack(alignment: .center, spacing: Space.xxs) {
                    if let track {
                        liveMark(track)
                        Text(Self.clipped(track.name, 34)).typography(Typography(size: 17, weight: .bold))
                        if !track.artist.isEmpty { Text(Self.clipped(track.artist, 34)).typography(.body).opacity(0.9) }
                        if !track.album.isEmpty { Text(Self.clipped(track.album, 36)).typography(.caption).opacity(0.75) }
                    } else {
                        Text("Nothing playing").typography(.title)
                        Text("Start something in Music or Spotify, or press play.").typography(.caption).opacity(0.85)
                    }
                }
                if let track, track.duration > 0 { scrubber(track) }
                GlassBar(spacing: Space.m) {
                    IconButton("backward.fill", label: "Previous", prominence: .onMedia, size: 34, key: "widget-large-prev") { try await self.tell("previous track") }
                    IconButton(track?.playing == true ? "pause.fill" : "play.fill", label: track?.playing == true ? "Pause" : "Play",
                               theme: theme, prominence: .filled, size: 42, key: "widget-large-playpause") { try await self.tell("playpause") }
                    IconButton("forward.fill", label: "Next", prominence: .onMedia, size: 34, key: "widget-large-next") { try await self.tell("next track") }
                }
                Spacer(minLength: 0)
            }
            .foreground(.onMedia)
            .padding(Space.l)
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
            .background(.scrim)
        }
    }
}

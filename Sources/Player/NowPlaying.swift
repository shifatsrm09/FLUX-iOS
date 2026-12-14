import MediaPlayer
import UIKit

/// One session per video. Commands and pending artwork expire with the session.
final class NowPlaying {
    private let commands = MPRemoteCommandCenter.shared()
    private var targets: [(MPRemoteCommand, Any)] = []
    private var artwork: Task<Void, Never>?
    private var info: [String: Any]
    private var duration = 0.0
    private var rate = 0.0
    private var elapsed = 0.0
    private var timestamp: TimeInterval?
    private var seekable: Bool?

    init(item: MediaItem, playback: Playback) {
        let defaults = UserDefaults.standard
        let normalize = defaults.object(forKey: "mediaTitleNormalization") as? Bool ?? true
        let title = normalize ? MediaTitleFormatter.normalized(item)?.title : nil
        info = [
            MPMediaItemPropertyTitle: title ?? item.title.withoutMediaExtension,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue
        ]
        let interval = defaults.object(forKey: "skipSeconds") as? Int ?? 10
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: interval)]
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: interval)]
        bind(commands.playCommand) { [weak playback] _ in playback?.play() }
        bind(commands.pauseCommand) { [weak playback] _ in playback?.pause() }
        bind(commands.togglePlayPauseCommand) { [weak playback] _ in playback?.toggle() }
        bind(commands.changePlaybackPositionCommand) { [weak self, weak playback] event in
            guard let self, self.duration > 0, let seek = event as? MPChangePlaybackPositionCommandEvent else { return }
            playback?.seek(seek.positionTime / self.duration)
        }
        for (command, sign) in [(commands.skipForwardCommand, 1.0), (commands.skipBackwardCommand, -1.0)] {
            bind(command) { [weak playback] event in
                guard let skip = event as? MPSkipIntervalCommandEvent else { return }
                playback?.jump(sign * skip.interval)
            }
        }
        bind(commands.nextTrackCommand) { [weak playback] _ in playback?.remoteEpisode.send(1) }
        bind(commands.previousTrackCommand) { [weak playback] _ in playback?.remoteEpisode.send(-1) }
        episodes(previous: false, next: false)

        let lookup = defaults.object(forKey: "posterLookup") as? Bool ?? true
        artwork = Task { @MainActor [weak self] in
            guard let image = await PosterArtwork.resolve(item, lookup: lookup)?.image,
                  !Task.isCancelled, let self else { return }
            self.info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            // Rebase the clock before republishing so late artwork never rewinds progress.
            self.publish(elapsed: self.predictedTime, rate: self.rate)
        }
    }

    private func bind(_ command: MPRemoteCommand, action: @escaping (MPRemoteCommandEvent) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.targets.isEmpty, event.command.isEnabled else { return }
                action(event)
            }
            return .success
        }
        targets.append((command, target))
    }

    func episodes(previous: Bool, next: Bool) {
        commands.previousTrackCommand.isEnabled = previous
        commands.nextTrackCommand.isEnabled = next
    }

    private var predictedTime: Double {
        guard let timestamp else { return elapsed }
        return elapsed + (ProcessInfo.processInfo.systemUptime - timestamp) * rate
    }

    func update(seconds: Double, length: Double, speed: Double, canSeek: Bool, force: Bool) {
        if seekable != canSeek || duration != length {
            seekable = canSeek
            commands.changePlaybackPositionCommand.isEnabled = canSeek && length > 0
            commands.skipForwardCommand.isEnabled = canSeek
            commands.skipBackwardCommand.isEnabled = canSeek
        }
        // iOS extrapolates from the last time and rate between transport changes.
        guard force || timestamp == nil || duration != length || speed != rate ||
              abs(seconds - predictedTime) > (speed == 0 ? 0.05 : 1) else { return }
        duration = length
        info[MPMediaItemPropertyPlaybackDuration] = length > 0 ? length : nil
        publish(elapsed: seconds, rate: speed)
    }

    private func publish(elapsed: Double, rate: Double) {
        self.elapsed = max(0, duration > 0 ? min(duration, elapsed) : elapsed)
        self.rate = rate
        timestamp = ProcessInfo.processInfo.systemUptime
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = self.elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func end() {
        artwork?.cancel()
        for (command, target) in targets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        targets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}

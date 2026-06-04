import Foundation
import AVFoundation
import CoreHaptics

class FeedbackManager {

    static let shared = FeedbackManager()

    private var synthesizer = AVSpeechSynthesizer()
    private var hapticEngine: CHHapticEngine?
    private var audioPlayer: AVAudioPlayer?
    private var audioPlayer2: AVAudioPlayer?
    private var useFirstPlayer = true
    private var beepTimer: Timer?
    var isPlayingStepBeep = false
    private var stepPlayer: AVAudioPlayer?
    private var stepPlayer2: AVAudioPlayer?
    private var useFirstStepPlayer = true
    private var currentObjects: [(centerX: Float, distance: Float?, risk: RiskLevel)] = []

    private init() {
        setupHaptics()
        setupAudioSession()
    }

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {}

        guard let url = Bundle.main.url(forResource: "beep", withExtension: "wav") else { return }
        audioPlayer = try? AVAudioPlayer(contentsOf: url)
        audioPlayer?.prepareToPlay()
        audioPlayer2 = try? AVAudioPlayer(contentsOf: url)
        audioPlayer2?.prepareToPlay()

        guard let stepUrl = Bundle.main.url(forResource: "step_beep", withExtension: "wav") else { return }
        stepPlayer = try? AVAudioPlayer(contentsOf: stepUrl)
        stepPlayer?.prepareToPlay()
        stepPlayer2 = try? AVAudioPlayer(contentsOf: stepUrl)
        stepPlayer2?.prepareToPlay()
    }

    // MARK: - TTS
    func speak(_ message: String, force: Bool = false) {
        DispatchQueue.global(qos: .userInitiated).async {
            if force {
                self.synthesizer.stopSpeaking(at: .immediate)
            } else {
                guard !self.synthesizer.isSpeaking else { return }
            }
            let utterance = AVSpeechUtterance(string: message)
            utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
            utterance.rate = 0.5
            self.synthesizer.speak(utterance)
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    // MARK: - 공간음향
    func startSpatialBeep(objects: [(label: String, centerX: Float, distance: Float?, risk: RiskLevel)]) {
        guard !objects.isEmpty else { stopSpatialBeep(); return }

        currentObjects = objects.map { (centerX: $0.centerX, distance: $0.distance, risk: $0.risk) }

        if beepTimer == nil {
            let thread = Thread {
                self.beepTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
                    guard let self = self else { return }
                    for obj in self.currentObjects {
                        let pan = (obj.centerX - 0.5) * 2.0
                        DispatchQueue.main.async {
                            self.playBeep(pan: pan, volume: 1.0)
                        }
                    }
                }
                RunLoop.current.run()
            }
            thread.start()
        }
    }

    func stopSpatialBeep() {
        beepTimer?.invalidate()
        beepTimer = nil
        audioPlayer?.stop()
        audioPlayer2?.stop()
    }

    private func playBeep(pan: Float, volume: Float) {
        let player = useFirstPlayer ? audioPlayer : audioPlayer2
        useFirstPlayer.toggle()
        player?.pan = pan
        player?.volume = volume
        player?.currentTime = 0
        player?.play()
    }

    // MARK: - 계단/턱 비프음 3번
    func playStepBeep() {
        guard !isPlayingStepBeep else { return }
        isPlayingStepBeep = true
        var count = 0
        DispatchQueue.main.async {
            Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] timer in
                guard let self = self else { return }
                let player = self.useFirstStepPlayer ? self.stepPlayer : self.stepPlayer2
                self.useFirstStepPlayer.toggle()
                player?.pan = 0
                player?.volume = 1.0
                player?.currentTime = 0
                player?.play()
                count += 1
                if count >= 3 {
                    timer.invalidate()
                    self.isPlayingStepBeep = false
                }
            }
        }
    }

    // MARK: - Haptics
    private func setupHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            hapticEngine = try CHHapticEngine()
            try hapticEngine?.start()
        } catch {}
    }

    func triggerHaptic() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics,
              let engine = hapticEngine else { return }

        let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0)
        let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [intensity, sharpness], relativeTime: 0)

        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {}
    }

    func shutdown() {
        stop()
        stopSpatialBeep()
        hapticEngine?.stop()
    }
}

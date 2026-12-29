import AVFoundation
import HintCore
import Synchronization

/// Where the sound of a recording can be listened to. The recording comes first: whoever offers a buffer here never waits,
/// and hears nothing of what becomes of it.
final class SoundTap: Sendable {
    /// Comes on the thread of the sound. The buffer is only good until it returns.
    typealias Listener = @Sendable (Voice, AVAudioPCMBuffer) -> Void

    /// Not the closure itself: a lock gives and takes back what it holds, and a closure would be wrapped once more every time.
    /// After minutes of sound the calls through all of that overflow the stack.
    private final class Kept: Sendable {
        let listener: Listener
        init(_ listener: @escaping Listener) { self.listener = listener }
    }

    /// Without a listener a buffer costs no more than a look at this.
    private let isOpen = Atomic(false)
    /// One for each side: the two threads must not meet here.
    private let them = Mutex<Kept?>(nil), me = Mutex<Kept?>(nil)

    func connect(_ listener: @escaping Listener) {
        let kept = Kept(listener)
        them.withLock { $0 = kept }
        me.withLock { $0 = kept }
        isOpen.store(true, ordering: .releasing)
    }

    /// One last buffer may still be on its way.
    func disconnect() {
        isOpen.store(false, ordering: .releasing)
        them.withLock { $0 = nil }
        me.withLock { $0 = nil }
    }

    func offer(_ voice: Voice, _ buffer: AVAudioPCMBuffer) {
        guard isOpen.load(ordering: .acquiring) else { return }
        // Taken only while the listener is being changed. Then this buffer is lost, and nobody waits.
        let kept = switch voice {
        case .them: them.withLockIfAvailable { $0 }
        case .me: me.withLockIfAvailable { $0 }
        }
        kept??.listener(voice, buffer)
    }
}

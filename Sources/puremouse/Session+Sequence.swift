import PureMouseKit

/// What started an action, for Sequence's one run at a time for each.
enum ActionSource: Hashable {
    /// A button: its click, double-click, hold, Hold and Move direction or Hold and Scroll.
    case button(UInt16)
    case thumbWheel
    /// A modifier key's wheel entry (Modifier Keys).
    case modifierWheel
}

/// One Sequence run: the steps as Kit decoded them, the next one, and the wait armed before it.
struct SequenceRun {
    let id: Int
    let sequence: ActionSequence
    let started: ContinuousClock.Instant
    var next = 0
    var wait: Deadline?
}

extension Session {
    /// Starts `sequence` for `source`, unless one is running for it already: a second press while
    /// it runs is ignored, so a run never doubles up. Steps go at once until a wait, which arms
    /// one deadline; the run ends after its last step, at `ActionSequence.runLimit`, or when the
    /// presses are dropped (`stopSequences`).
    func startSequence(_ sequence: ActionSequence, from source: ActionSource) {
        guard !finished else { return }
        guard sequences[source] == nil else {
            Log.debug("\(name): a sequence is running, so this one is ignored")
            return
        }
        sequenceRuns &+= 1
        sequences[source] = SequenceRun(id: sequenceRuns, sequence: sequence, started: environment.now())
        Log.debug("\(name): sequence of \(sequence.steps.count) steps")
        continueSequence(source, sequenceRuns)
    }

    /// Performs run `id`'s steps from the next, until a wait that is not zero, the end or the
    /// limit. Each step is checked against the limit before it goes: a step past it, or a wait
    /// that would end past it, ends the run with the rest left undone. A step that stops every
    /// run (Switch to Computer) ends the loop, since the run is no longer stored.
    private func continueSequence(_ source: ActionSource, _ id: Int) {
        while var run = sequences[source], run.id == id {
            run.wait = nil
            let steps = run.sequence.steps
            guard run.next < steps.count else {
                sequences[source] = nil
                return
            }
            let elapsed = environment.now() - run.started
            let step = steps[run.next]
            run.next += 1
            switch step {
            case .action(let action):
                guard elapsed < ActionSequence.runLimit else { return timedOut(source, run) }
                sequences[source] = run
                perform(action, from: source)
            case .wait(let ms):
                let delay = Duration.milliseconds(ms)
                guard elapsed + delay <= ActionSequence.runLimit else { return timedOut(source, run) }
                guard ms > 0 else {
                    sequences[source] = run
                    continue
                }
                run.wait = environment.deadline(delay) { [weak self] in self?.continueSequence(source, id) }
                sequences[source] = run
                return
            }
        }
    }

    private func timedOut(_ source: ActionSource, _ run: SequenceRun) {
        sequences[source] = nil
        Log.info("\(name): sequence stopped at step \(run.next) of \(run.sequence.steps.count): "
                 + "a run lasts at most \(ActionSequence.runLimit.components.seconds) s")
    }

    /// Stops every run, cancelling its wait, and keeps nothing of it: a disconnect, a reload, a
    /// pause, quitting and a hand-off to another Mac all come here (`dropHeld`).
    func stopSequences() {
        guard !sequences.isEmpty else { return }
        for run in sequences.values { run.wait?.cancel() }
        sequences = [:]
        Log.debug("\(name): sequences stopped")
    }
}

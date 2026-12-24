/// Application and component lifecycle contracts.
///
/// This module defines *states and transitions only* — no reactive
/// rendering, scheduling or DOM reconciliation. Those belong to later
/// milestones; the contracts here are what they will plug into.
library;

import 'errors.dart';

// ---------------------------------------------------------------------------
// Application lifecycle
// ---------------------------------------------------------------------------

/// States of an application (server, tooling host, ...).
enum LifecycleState {
  /// Constructed, not initialized.
  created,

  /// Initialization completed successfully.
  initialized,

  /// Start in progress.
  starting,

  /// Accepting work.
  running,

  /// Shutdown in progress.
  stopping,

  /// Fully stopped; resources released.
  stopped,

  /// Initialization or runtime failed; resources cleaned up.
  failed,
}

/// Explicit application lifecycle with enforced transitions.
///
/// ```dart
/// final life = ApplicationLifecycle();
/// life.transition(LifecycleState.initialized); // ok
/// life.transition(LifecycleState.starting);    // ok
/// life.transition(LifecycleState.running);     // ok
/// life.transition(LifecycleState.stopping);    // ok
/// life.transition(LifecycleState.stopped);     // ok
/// ```
///
/// Invalid transitions throw [LifecycleError] and leave the state
/// unchanged. [onFailure] moves any non-terminal state to [failed] after
/// attempting cleanup semantics owned by the caller.
class ApplicationLifecycle {
  ApplicationLifecycle({this.onStateChange});

  static const Map<LifecycleState, Set<LifecycleState>>
  _allowed = <LifecycleState, Set<LifecycleState>>{
    LifecycleState.created: {LifecycleState.initialized, LifecycleState.failed},
    LifecycleState.initialized: {
      LifecycleState.starting,
      LifecycleState.stopping,
      LifecycleState.stopped,
      LifecycleState.failed,
    },
    LifecycleState.starting: {
      LifecycleState.running,
      LifecycleState.stopping,
      LifecycleState.failed,
    },
    LifecycleState.running: {LifecycleState.stopping, LifecycleState.failed},
    LifecycleState.stopping: {LifecycleState.stopped, LifecycleState.failed},
    LifecycleState.stopped: {LifecycleState.initialized, LifecycleState.failed},
    LifecycleState.failed: {LifecycleState.created},
  };

  LifecycleState _state = LifecycleState.created;

  /// Current state.
  LifecycleState get state => _state;

  /// Notified after every successful transition.
  final void Function(LifecycleState from, LifecycleState to)? onStateChange;

  /// Whether [to] is a legal next state from the current state.
  bool canTransition(LifecycleState to) =>
      _allowed[_state]?.contains(to) ?? false;

  /// Moves to [to], or throws [LifecycleError] without changing state.
  void transition(LifecycleState to) {
    if (_state == to) return; // idempotent no-op
    if (!canTransition(to)) {
      throw LifecycleError(
        'invalid lifecycle transition ${_state.name} → ${to.name}',
        code: 'LAHG_CORE1010',
      );
    }
    final from = _state;
    _state = to;
    onStateChange?.call(from, to);
  }

  /// Moves to [LifecycleState.failed] from any non-terminal state.
  ///
  /// From [stopped] or [failed] this throws — a terminal state cannot
  /// fail again without an explicit [reset].
  void fail({Object? cause, StackTrace? stackTrace}) {
    if (_state == LifecycleState.failed || _state == LifecycleState.stopped) {
      throw LifecycleError(
        'cannot fail from ${_state.name}',
        code: 'LAHG_CORE1011',
        cause: cause,
        stackTrace: stackTrace,
      );
    }
    transition(LifecycleState.failed);
  }

  /// Returns a failed lifecycle to [created] so it can be retried.
  void reset() {
    if (_state != LifecycleState.failed) {
      throw LifecycleError(
        'reset is only allowed from failed, current: ${_state.name}',
        code: 'LAHG_CORE1012',
      );
    }
    transition(LifecycleState.created);
  }

  /// Whether the application is initialized and ready to start.
  bool get isReady =>
      _state == LifecycleState.initialized || _state == LifecycleState.running;

  /// Whether the application is fully stopped.
  bool get isStopped => _state == LifecycleState.stopped;
}

// ---------------------------------------------------------------------------
// Component lifecycle
// ---------------------------------------------------------------------------

/// Stages of a component instance.
///
/// Establishes contracts only — mounting does not imply a DOM; later
/// milestones map these stages onto hydration and updates.
enum ComponentState {
  /// Constructed with props, not initialized.
  created,

  /// First-time setup completed (state cells, refs).
  initialized,

  /// Attached to a render tree / host.
  mounted,

  /// Props or state changed while mounted.
  updated,

  /// Detached from the tree; resources may still be held.
  unmounted,

  /// Fully released; the instance is dead.
  disposed,
}

/// Enforces component stage transitions.
///
/// ```dart
/// final c = ComponentLifecycle();
/// c.transition(ComponentState.initialized);
/// c.transition(ComponentState.mounted);
/// c.transition(ComponentState.updated); // ok
/// c.transition(ComponentState.unmounted);
/// c.transition(ComponentState.disposed);
/// ```
class ComponentLifecycle {
  ComponentLifecycle({this.onStateChange});

  static const Map<ComponentState, Set<ComponentState>> _allowed =
      <ComponentState, Set<ComponentState>>{
        ComponentState.created: {
          ComponentState.initialized,
          ComponentState.disposed,
        },
        ComponentState.initialized: {
          ComponentState.mounted,
          ComponentState.disposed,
        },
        ComponentState.mounted: {
          ComponentState.updated,
          ComponentState.unmounted,
          ComponentState.disposed,
        },
        ComponentState.updated: {
          ComponentState.updated,
          ComponentState.unmounted,
          ComponentState.disposed,
        },
        ComponentState.unmounted: {
          ComponentState.disposed,
          // Re-mount after unmount (e.g. keyed re-insert).
          ComponentState.mounted,
        },
        ComponentState.disposed: <ComponentState>{},
      };

  ComponentState _state = ComponentState.created;

  /// Current stage.
  ComponentState get state => _state;

  /// Notified after every successful transition.
  final void Function(ComponentState from, ComponentState to)? onStateChange;

  /// Whether [to] is legal from the current stage.
  bool canTransition(ComponentState to) =>
      _allowed[_state]?.contains(to) ?? false;

  /// Moves to [to], or throws [LifecycleError] without changing state.
  void transition(ComponentState to) {
    if (_state == to && to != ComponentState.updated) return;
    if (!canTransition(to)) {
      throw LifecycleError(
        'invalid component transition ${_state.name} → ${to.name}',
        code: 'LAHG_CORE1020',
      );
    }
    final from = _state;
    _state = to;
    onStateChange?.call(from, to);
  }

  /// Whether the component is attached to a tree.
  bool get isMounted =>
      _state == ComponentState.mounted || _state == ComponentState.updated;

  /// Whether the component has been disposed.
  bool get isDisposed => _state == ComponentState.disposed;
}

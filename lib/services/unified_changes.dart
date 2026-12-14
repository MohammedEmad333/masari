import 'dart:async';

/// Repositories used outside AppController publish only a change signal.
final unifiedChanges = StreamController<void>.broadcast();

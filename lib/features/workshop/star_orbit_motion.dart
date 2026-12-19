import 'dart:math' as math;

import 'idea_workspace.dart';

const orbitTau = 2 * math.pi;
const orbitFlight = .41;
const _idle = .62;
const _maximum = 2.6;

double orbitEase(double value) {
  final x = value.clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}

typedef OrbitSample = ({double angle, double speed});

/// State snapshots repeat the entire log. Count only received model output.
int orbitOutputTokens(IdeaRow snapshot) {
  var total = 0;
  for (final event in ideaRows(snapshot['runEvents'] ?? [])) {
    if (event['kind'] != 'model') continue;
    final output = event['usage']?['outputTokens'];
    if (output is int && output > 0) total += output;
  }
  return total;
}

/// The current ramp supersedes the previous ramp at its exact angle and
/// velocity. Sampling uses elapsed seconds and works independently of FPS.
class StarOrbitMotion {
  int _tokens = 0;
  double _at = 0, _target = 0, _duration = 0;
  late OrbitSample _from;

  void receive(double time, int tokens) {
    if (tokens <= _tokens || time < _at) return;
    _from = sample(time);
    _tokens = tokens;
    _at = time;
    _target = .72 + (_maximum - .72) * math.min(1, tokens / 3200);
    _duration = 1.18 + .55 * (_target - _from.speed);
  }

  OrbitSample sample(double time) {
    if (_tokens == 0) {
      return (
        angle: _idle * time + .06 * math.sin(1.12 * time),
        speed: _idle + .0672 * math.cos(1.12 * time),
      );
    }
    final dt = time - _at;
    final u = (dt / _duration).clamp(0.0, 1.0);
    final integral =
        _duration * u * u * u * (1 - .5 * u) + math.max(0.0, dt - _duration);
    final change = _target - _from.speed;
    return (
      angle: _from.angle + _from.speed * dt + change * integral,
      speed: _from.speed + change * orbitEase(u),
    );
  }
}

/// One continuous turn per result, in the order returned by the worker.
/// The selected illustration leaves at six o'clock without stopping the deck.
class OrbitDeal {
  OrbitDeal(this.at, OrbitSample start, List<int> indices, int deckSize) {
    final build = ((start.speed - _idle) / (_maximum - _idle)).clamp(0.0, 1.0);
    var angle = start.angle, elapsed = 0.0;
    for (final (slot, index) in indices.indexed) {
      var distance = (math.pi - index * orbitTau / deckSize - angle) % orbitTau;
      if (slot == 0 && distance < .65 + .35 * build) distance += orbitTau;
      final duration = slot == 0
          ? .235 + .077 * distance + .24 * (1 - build)
          : .15 + .062 * distance;
      turns.add(OrbitTurn(index, slot, angle, distance, elapsed, duration));
      angle += distance;
      elapsed += duration;
    }
    var speed = start.speed;
    for (final (i, turn) in turns.indexed) {
      turn.inSpeed = speed;
      final pace = turn.distance / turn.duration;
      if (i + 1 < turns.length) {
        final next = turns[i + 1];
        speed = 2 / (1 / pace + next.duration / next.distance);
      } else {
        speed = pace;
      }
      turn.outSpeed = speed;
    }
  }

  final double at;
  final turns = <OrbitTurn>[];
  double get clear => turns.last.release;
  double get settle => clear + orbitFlight;
  double get done => settle + .30;

  double angleAt(double elapsed) {
    for (final turn in turns) {
      if (elapsed >= turn.release) continue;
      final u = (elapsed - turn.start) / turn.duration;
      return turn.angle +
          turn.distance * orbitEase(u) +
          turn.duration *
              u *
              (1 - u) *
              ((1 - u) * turn.inSpeed - u * turn.outSpeed);
    }
    final last = turns.last;
    return last.angle + last.distance + last.outSpeed * (elapsed - clear);
  }
}

class OrbitTurn {
  OrbitTurn(
    this.index,
    this.slot,
    this.angle,
    this.distance,
    this.start,
    this.duration,
  );
  final int index, slot;
  final double angle, distance, start, duration;
  late final double inSpeed, outSpeed;
  double get release => start + duration;
}

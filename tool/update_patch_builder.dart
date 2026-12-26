/// Builds the patch that `lib/features/updates/apk_patch.dart` applies.
///
/// The matching is bsdiff (Colin Percival, BSD-2-Clause): a suffix array of
/// the old file, then approximate matches whose byte differences compress to
/// almost nothing. That matters for compiled Dart code, where a small change
/// shifts many addresses. Only the container differs, so the phone needs no
/// extra library.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:porta/features/updates/apk_patch.dart';

/// The whole patch file, turning [old] into [neu].
Uint8List buildPatch(Uint8List old, Uint8List neu) {
  final body = BytesBuilder(copy: false);
  void number(int value, int bytes) {
    final data = ByteData(8)..setUint64(0, value, Endian.little);
    body.add(data.buffer.asUint8List(0, bytes));
  }

  number(old.length, 8);
  body.add(sha256.convert(old).bytes);
  number(neu.length, 8);
  body.add(sha256.convert(neu).bytes);

  _diff(old, neu, (oldAt, newAt, add, copy) {
    if (add + copy == 0) return;
    number(oldAt, 8);
    number(add, 4);
    number(copy, 4);
    final delta = Uint8List(add);
    for (var i = 0; i < add; i++) {
      delta[i] = (neu[newAt + i] - old[oldAt + i]) & 0xff;
    }
    body.add(delta);
    body.add(Uint8List.sublistView(neu, newAt + add, newAt + add + copy));
  });

  return (BytesBuilder(copy: false)
        ..add(patchMagic.codeUnits)
        ..add(GZipCodec(level: 9).encode(body.takeBytes())))
      .takeBytes();
}

typedef _Record = void Function(int oldAt, int newAt, int add, int copy);

void _diff(Uint8List old, Uint8List neu, _Record record) {
  final suffixes = _suffixArray(old);
  var scan = 0, length = 0, match = 0;
  var lastScan = 0, lastMatch = 0, lastOffset = 0;
  while (scan < neu.length) {
    var oldScore = 0;
    var scored = scan += length;
    for (; scan < neu.length; scan++) {
      (match, length) = _search(suffixes, old, neu, scan);
      for (; scored < scan + length; scored++) {
        final at = scored + lastOffset;
        if (at >= 0 && at < old.length && old[at] == neu[scored]) oldScore++;
      }
      if ((length == oldScore && length != 0) || length > oldScore + 8) break;
      final at = scan + lastOffset;
      if (at >= 0 && at < old.length && old[at] == neu[scan]) oldScore--;
    }
    if (length == oldScore && scan != neu.length) continue;

    // Grow the last match forwards and this one backwards, as far as at
    // least half of the bytes still agree.
    var forward = 0;
    for (
      var i = 0, same = 0, best = 0;
      lastScan + i < scan && lastMatch + i < old.length;
    ) {
      if (old[lastMatch + i] == neu[lastScan + i]) same++;
      i++;
      if (same * 2 - i > best * 2 - forward) {
        best = same;
        forward = i;
      }
    }
    var backward = 0;
    if (scan < neu.length) {
      for (
        var i = 1, same = 0, best = 0;
        scan >= lastScan + i && match >= i;
        i++
      ) {
        if (old[match - i] == neu[scan - i]) same++;
        if (same * 2 - i > best * 2 - backward) {
          best = same;
          backward = i;
        }
      }
    }
    if (lastScan + forward > scan - backward) {
      final overlap = (lastScan + forward) - (scan - backward);
      var score = 0, best = 0, keep = 0;
      for (var i = 0; i < overlap; i++) {
        if (neu[lastScan + forward - overlap + i] ==
            old[lastMatch + forward - overlap + i]) {
          score++;
        }
        if (neu[scan - backward + i] == old[match - backward + i]) score--;
        if (score > best) {
          best = score;
          keep = i + 1;
        }
      }
      forward += keep - overlap;
      backward -= keep;
    }
    record(
      lastMatch,
      lastScan,
      forward,
      (scan - backward) - (lastScan + forward),
    );
    lastScan = scan - backward;
    lastMatch = match - backward;
    lastOffset = match - scan;
  }
}

/// Where the longest match for `neu[from...]` starts in [old], and its length.
(int, int) _search(Int32List suffixes, Uint8List old, Uint8List neu, int from) {
  var low = 0, high = old.length;
  while (high - low >= 2) {
    final middle = low + (high - low) ~/ 2;
    final start = suffixes[middle];
    final count = min(old.length - start, neu.length - from);
    var i = 0;
    while (i < count && old[start + i] == neu[from + i]) {
      i++;
    }
    if (i < count && old[start + i] < neu[from + i]) {
      low = middle;
    } else {
      high = middle;
    }
  }
  int matching(int start) {
    final count = min(old.length - start, neu.length - from);
    var i = 0;
    while (i < count && old[start + i] == neu[from + i]) {
      i++;
    }
    return i;
  }

  final first = matching(suffixes[low]);
  final second = matching(suffixes[high]);
  return first > second ? (suffixes[low], first) : (suffixes[high], second);
}

/// Larsson and Sadakane's suffix sort, as bsdiff uses it. The result has one
/// entry more than [old]: the empty suffix comes first.
Int32List _suffixArray(Uint8List old) {
  final size = old.length;
  final order = Int32List(size + 1);
  final rank = Int32List(size + 1);
  final buckets = Int32List(256);
  for (var i = 0; i < size; i++) {
    buckets[old[i]]++;
  }
  for (var i = 1; i < 256; i++) {
    buckets[i] += buckets[i - 1];
  }
  for (var i = 255; i > 0; i--) {
    buckets[i] = buckets[i - 1];
  }
  buckets[0] = 0;
  for (var i = 0; i < size; i++) {
    order[++buckets[old[i]]] = i;
  }
  order[0] = size;
  for (var i = 0; i < size; i++) {
    rank[i] = buckets[old[i]];
  }
  rank[size] = 0;
  for (var i = 1; i < 256; i++) {
    if (buckets[i] == buckets[i - 1] + 1) order[buckets[i]] = -1;
  }
  order[0] = -1;

  for (var step = 1; order[0] != -(size + 1); step += step) {
    var sorted = 0;
    var i = 0;
    while (i < size + 1) {
      if (order[i] < 0) {
        sorted -= order[i];
        i -= order[i];
      } else {
        if (sorted != 0) order[i - sorted] = -sorted;
        final length = rank[order[i]] + 1 - i;
        _split(order, rank, i, length, step);
        i += length;
        sorted = 0;
      }
    }
    if (sorted != 0) order[i - sorted] = -sorted;
  }
  for (var i = 0; i < size + 1; i++) {
    order[rank[i]] = i;
  }
  return order;
}

void _split(Int32List order, Int32List rank, int start, int length, int step) {
  void swap(int a, int b) {
    final held = order[a];
    order[a] = order[b];
    order[b] = held;
  }

  int key(int at) => rank[order[at] + step];

  if (length < 16) {
    var count = 0;
    for (var k = start; k < start + length; k += count) {
      count = 1;
      var lowest = key(k);
      for (var i = 1; k + i < start + length; i++) {
        if (key(k + i) < lowest) {
          lowest = key(k + i);
          count = 0;
        }
        if (key(k + i) == lowest) {
          swap(k + count, k + i);
          count++;
        }
      }
      for (var i = 0; i < count; i++) {
        rank[order[k + i]] = k + count - 1;
      }
      if (count == 1) order[k] = -1;
    }
    return;
  }

  final pivot = key(start + length ~/ 2);
  var below = 0, equal = 0;
  for (var i = start; i < start + length; i++) {
    if (key(i) < pivot) below++;
    if (key(i) == pivot) equal++;
  }
  final first = start + below;
  final after = first + equal;
  var i = start, j = 0, k = 0;
  while (i < first) {
    if (key(i) < pivot) {
      i++;
    } else if (key(i) == pivot) {
      swap(i, first + j);
      j++;
    } else {
      swap(i, after + k);
      k++;
    }
  }
  while (first + j < after) {
    if (key(first + j) == pivot) {
      j++;
    } else {
      swap(first + j, after + k);
      k++;
    }
  }
  if (first > start) _split(order, rank, start, first - start, step);
  for (var at = first; at < after; at++) {
    rank[order[at]] = after - 1;
  }
  if (first == after - 1) order[first] = -1;
  if (start + length > after) {
    _split(order, rank, after, start + length - after, step);
  }
}

// Prints the release body prefix for VERSION. GitHub appends its generated
// changelog after this title and rider-facing details block. The marked lines
// are also read by the update screen (`riderNotes`, lib/state/ota_state.dart).
//
//   dart run scripts/rider_notes.dart 0.5.0-beta.1
import 'dart:io';

import 'package:opendash/models/release_notes.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run scripts/rider_notes.dart <version>');
    exit(64);
  }
  final notes = releaseNotes[args.single];
  stdout.writeln('## OpenDash ${args.single}\n');
  stdout.writeln('<details>\n<summary>Shown on the scooter</summary>\n');
  stdout.writeln('<!-- app -->');
  if (notes != null) {
    for (final n in notes.items) {
      final only = switch (n.needs) {
        null => '',
        NoteNeed.customRide => ' (MoveOS 5)',
      };
      stdout.writeln('${n.kind.word}  ${n.text}$only\n');
    }
  }
  stdout.writeln('<!-- /app -->\n\n</details>\n');
}

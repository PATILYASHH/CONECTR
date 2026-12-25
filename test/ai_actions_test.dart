import 'dart:io';

import 'package:conectr/core/ai/ai_actions.dart';
import 'package:conectr/core/ai/ai_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the notification payload says which app and suggestion', () {
    const id = '0f8fad5b-d9cb-469f-a165-70867728950e';
    final p = AiActions.payload(AiApp.planr, id);
    expect(AiActions.parse(p), (app: AiApp.planr, id: id));
    expect(AiActions.parse('open-xpenc'), isNull);
    expect(AiActions.parse('ai|fitns|$id'), (app: AiApp.fitns, id: id));
    expect(AiActions.parse('ai|other|$id'), isNull);
    expect(AiActions.parse('ai|xpenc|'), isNull);
    expect(AiActions.parse(null), isNull);
  });

  test('a Reject from the notification queues like the app\'s answers', () async {
    final root = await Directory.systemTemp.createTemp('ai_actions');
    addTearDown(() => root.delete(recursive: true));
    final files = AiFiles(() async => root);
    await files.queueAnswer(AiApp.xpenc, 'a', 'rejected');
    await files.queueAnswer(AiApp.xpenc, 'b', 'rejected');
    final answers = await files.answers(AiApp.xpenc);
    expect(answers.map((a) => (a.id, a.status)), [
      ('a', 'rejected'),
      ('b', 'rejected'),
    ]);
    expect(answers.first.result, isNull);
  });
}

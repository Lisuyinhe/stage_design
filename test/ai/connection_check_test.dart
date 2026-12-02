import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/ai/connection_check.dart';

void main() {
  test('连接检查在服务可达时返回 true，不可达时返回 false', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = server.forEach((request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    final uri = Uri.parse('http://127.0.0.1:${server.port}');

    expect(await checkAiConnection(uri), isTrue);

    await server.close(force: true);
    await serving;
    expect(await checkAiConnection(uri), isFalse);
  });
}

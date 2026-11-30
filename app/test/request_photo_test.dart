import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmcs/api.dart';
import 'package:rmcs/mobile_request_photo.dart';

class _PhotoApi extends Api {
  final downloaded = <String>[];
  @override
  Future<Data> get(String path) async => {
    'photos': switch (path) {
      'complaints/one' => [
        {'stage': 'After', 'id': 'after-one'},
        {'stage': 'Before', 'id': 'before-one'},
      ],
      'complaints/two' => [
        {'stage': 'After', 'id': 'after-two'},
      ],
      _ => [],
    },
  };
  @override
  Future<Uint8List> photo(String id) async {
    downloaded.add(id);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+XK1kAAAAASUVORK5CYII=',
    );
  }
}

void main() {
  testWidgets(
    'Thumbnails request only a photo listed for the current request',
    (tester) async {
      final api = _PhotoApi();
      addTearDown(api.dispose);
      for (final id in ['one', 'two', 'empty']) {
        await tester.pumpWidget(
          MaterialApp(
            home: MobileRequestPhoto(
              api: api,
              id: id,
              fallback: const Icon(Icons.image_outlined),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(api.downloaded, ['before-one', 'after-two']);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    },
  );
}

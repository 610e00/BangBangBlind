import 'package:flutter/material.dart';

import 'camera_edge_v7_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: CameraEdgeV7Page(),
    ),
  );
}

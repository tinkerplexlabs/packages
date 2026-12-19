import 'package:flutter/material.dart';
import 'package:tinkerplex_lofi/tinkerplex_lofi.dart';

void main() => runApp(const ExampleApp());

class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  final _lofi = LofiPlayer();

  @override
  void dispose() {
    _lofi.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('TinkerPlex Lofi')),
        body: ListenableBuilder(
          listenable: _lofi,
          builder: (context, _) => ListView(
            children: [
              SwitchListTile(
                title: const Text('Music'),
                value: _lofi.isPlaying,
                onChanged: (on) => on ? _lofi.play() : _lofi.pause(),
              ),
              ListTile(
                title: const Text('Volume'),
                subtitle: Slider(
                  value: _lofi.volume,
                  onChanged: (v) => _lofi.volume = v,
                ),
              ),
              ListTile(
                title: const Text('New key and chords'),
                enabled: _lofi.isPlaying,
                onTap: _lofi.nextSection,
              ),
              Builder(
                builder: (context) => ListTile(
                  title: const Text('Licenses'),
                  onTap: () => showLicensePage(context: context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

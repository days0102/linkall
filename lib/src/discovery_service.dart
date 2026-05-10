import 'dart:async';
import 'dart:io';

import 'package:mdns_dart/mdns_dart.dart';

import 'device_identity.dart';
import 'models.dart';

class DiscoveryService {
  DiscoveryService({required LocalDevice localDevice, required int port})
    : _localDevice = localDevice,
      _port = port;

  static const serviceType = '_linkall._tcp';

  final LocalDevice _localDevice;
  final int _port;
  final _devicesController = StreamController<List<DeviceInfo>>.broadcast();
  final Map<String, DeviceInfo> _devices = {};

  MDNSServer? _server;
  Timer? _scanTimer;

  Stream<List<DeviceInfo>> get devicesStream => _devicesController.stream;

  List<DeviceInfo> get devices => _sortedDevices();

  Future<void> start() async {
    await _startAdvertising();
    await scan();
    _scanTimer = Timer.periodic(const Duration(seconds: 4), (_) => scan());
  }

  Future<void> stop() async {
    _scanTimer?.cancel();
    _scanTimer = null;
    await _server?.stop();
    _server = null;
    await _devicesController.close();
  }

  Future<void> scan() async {
    try {
      final stream = await MDNSClient.query(
        QueryParams(
          service: serviceType,
          timeout: const Duration(milliseconds: 1400),
          reusePort: true,
          disableIPv6: true,
        ),
      );
      final entries = await stream.toList();
      final now = DateTime.now();
      for (final entry in entries) {
        final txt = MDNSService.parseTXTRecords(entry.infoFields);
        final id = txt['deviceId'];
        if (id == null || id == _localDevice.id) {
          continue;
        }

        final address = _selectAddress(entry);
        if (address == null) {
          continue;
        }

        _devices[id] = DeviceInfo(
          id: id,
          name: txt['deviceName'] ?? entry.name,
          platform: txt['platform'] ?? '',
          address: address.address,
          port: int.tryParse(txt['httpPort'] ?? '') ?? entry.port,
          lastSeen: now,
        );
      }

      _devices.removeWhere(
        (_, device) =>
            now.difference(device.lastSeen) > const Duration(seconds: 18),
      );
      _emit();
    } catch (_) {
      _emit();
    }
  }

  Future<void> _startAdvertising() async {
    final ips = await _localAddresses();
    final service = await MDNSService.create(
      instance: _localDevice.id,
      service: serviceType,
      hostName:
          '${_safeDnsLabel(_localDevice.name)}-${_localDevice.id.substring(0, 8)}.local.',
      port: _port,
      ips: ips,
      txt: MDNSService.createTXTRecords({
        'deviceId': _localDevice.id,
        'deviceName': _localDevice.name,
        'platform': _localDevice.platform,
        'httpPort': '$_port',
        'protocolVersion': '1',
      }),
    );
    _server = MDNSServer(MDNSServerConfig(zone: service, reusePort: true));
    await _server!.start();
  }

  Future<List<InternetAddress>> _localAddresses() async {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    final addresses = interfaces
        .expand((interface) => interface.addresses)
        .where((address) => !address.isLoopback)
        .toList();
    if (addresses.isNotEmpty) {
      return addresses;
    }
    return [InternetAddress.loopbackIPv4];
  }

  InternetAddress? _selectAddress(ServiceEntry entry) {
    final addresses = entry.allAddresses
        .where((address) => address.type == InternetAddressType.IPv4)
        .where((address) => !address.isLoopback)
        .toList();
    if (addresses.isNotEmpty) {
      return addresses.first;
    }
    return entry.primaryAddress;
  }

  List<DeviceInfo> _sortedDevices() {
    final list = _devices.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  void _emit() {
    if (!_devicesController.isClosed) {
      _devicesController.add(_sortedDevices());
    }
  }

  String _safeDnsLabel(String input) {
    final value = input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    if (value.isEmpty) {
      return 'linkall';
    }
    return value.length > 40 ? value.substring(0, 40) : value;
  }
}

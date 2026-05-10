import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/device_identity.dart';
import 'src/discovery_service.dart';
import 'src/file_utils.dart';
import 'src/models.dart';
import 'src/platform_network.dart';
import 'src/transfer_client.dart';
import 'src/transfer_server.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LinkAllApp());
}

class LinkAllApp extends StatelessWidget {
  const LinkAllApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF0F766E);
    return MaterialApp(
      title: 'LinkAll',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF7F8FA),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  LocalDevice? _localDevice;
  DiscoveryService? _discovery;
  TransferServer? _server;
  TransferClient? _client;
  StreamSubscription<List<DeviceInfo>>? _devicesSubscription;

  final List<DeviceInfo> _devices = [];
  final Map<String, TransferRecord> _records = {};
  bool _starting = true;
  String? _startupError;

  @override
  void initState() {
    super.initState();
    unawaited(_startServices());
  }

  @override
  void dispose() {
    _devicesSubscription?.cancel();
    unawaited(_discovery?.stop());
    unawaited(_server?.stop());
    unawaited(PlatformNetworkSupport.disableMulticast());
    super.dispose();
  }

  Future<void> _startServices() async {
    try {
      await PlatformNetworkSupport.enableMulticast();
      final localDevice = await DeviceIdentityStore().load();
      final server = TransferServer(
        onIncomingOffer: _handleIncomingOffer,
        onRecord: _upsertRecord,
      );
      await server.start();

      final discovery = DiscoveryService(
        localDevice: localDevice,
        port: server.port,
      );
      await discovery.start();

      final client = TransferClient(
        localDevice: localDevice,
        onRecord: _upsertRecord,
      );

      _devicesSubscription = discovery.devicesStream.listen((devices) {
        if (!mounted) {
          return;
        }
        setState(() {
          _devices
            ..clear()
            ..addAll(devices);
        });
      });

      if (!mounted) {
        return;
      }
      setState(() {
        _localDevice = localDevice;
        _server = server;
        _discovery = discovery;
        _client = client;
        _starting = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _startupError = error.toString();
        _starting = false;
      });
    }
  }

  void _upsertRecord(TransferRecord record) {
    if (!mounted) {
      return;
    }
    setState(() {
      _records[record.id] = record;
    });
  }

  void _handleIncomingOffer(PendingIncomingOffer pending) {
    if (!mounted) {
      pending.complete(false);
      return;
    }
    unawaited(_showIncomingDialog(pending));
  }

  Future<void> _showIncomingDialog(PendingIncomingOffer pending) async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        final offer = pending.offer;
        return AlertDialog(
          title: const Text('接收传输？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _DialogLine(label: '来源', value: offer.senderName),
              _DialogLine(label: '类型', value: offer.kind.label),
              _DialogLine(label: '名称', value: offer.name),
              _DialogLine(label: '大小', value: formatBytes(offer.size)),
              if (offer.kind == PayloadKind.folder)
                _DialogLine(label: '文件数', value: '${offer.fileCount}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('拒绝'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('接收'),
            ),
          ],
        );
      },
    );
    pending.complete(accepted ?? false);
  }

  Future<void> _sendFile(DeviceInfo device) async {
    await _sendPayload(device, () => pickFilePayload());
  }

  Future<void> _sendFolder(DeviceInfo device) async {
    await _sendPayload(device, () => pickFolderPayload());
  }

  Future<void> _sendText(DeviceInfo device) async {
    final text = await showDialog<String>(
      context: context,
      builder: (context) => const _TextPayloadDialog(),
    );
    if (text == null) {
      return;
    }
    await _sendPayload(device, () => textPayload(text));
  }

  Future<void> _sendClipboard(DeviceInfo device) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.trim().isEmpty) {
      _showSnack('剪贴板没有可发送的文本');
      return;
    }
    await _sendPayload(device, () => textPayload(text));
  }

  Future<void> _sendPayload(
    DeviceInfo device,
    Future<TransferPayload?> Function() buildPayload,
  ) async {
    final client = _client;
    if (client == null) {
      return;
    }
    try {
      final payload = await buildPayload();
      if (payload == null) {
        return;
      }
      unawaited(client.send(device, payload));
    } catch (error) {
      _showSnack('准备传输失败：$error');
    }
  }

  void _showSnack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _scanNow() async {
    await _discovery?.scan();
  }

  @override
  Widget build(BuildContext context) {
    final localDevice = _localDevice;
    final records = _records.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return Scaffold(
      appBar: AppBar(
        title: const Text('LinkAll'),
        actions: [
          IconButton(
            tooltip: '刷新附近设备',
            onPressed: _starting ? null : _scanNow,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 920;
            final content = [
              _StatusPanel(
                loading: _starting,
                error: _startupError,
                localDevice: localDevice,
                port: _server?.port,
              ),
              _DevicesPanel(
                devices: _devices,
                loading: _starting,
                onSendFile: _sendFile,
                onSendFolder: _sendFolder,
                onSendText: _sendText,
                onSendClipboard: _sendClipboard,
              ),
              _TransfersPanel(records: records),
            ];

            if (isWide) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 360,
                      child: Column(
                        children: [
                          content[0],
                          const SizedBox(height: 16),
                          Expanded(child: content[1]),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: content[2]),
                  ],
                ),
              );
            }

            return ListView.separated(
              padding: const EdgeInsets.all(16),
              itemBuilder: (context, index) => content[index],
              separatorBuilder: (context, index) => const SizedBox(height: 16),
              itemCount: content.length,
            );
          },
        ),
      ),
    );
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.loading,
    required this.error,
    required this.localDevice,
    required this.port,
  });

  final bool loading;
  final String? error;
  final LocalDevice? localDevice;
  final int? port;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hub, color: colorScheme.primary),
              const SizedBox(width: 10),
              Text('本机', style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
          const SizedBox(height: 16),
          if (loading)
            const LinearProgressIndicator()
          else if (error != null)
            _InfoBanner(
              icon: Icons.error_outline,
              text: '启动失败：$error',
              tone: _BannerTone.error,
            )
          else ...[
            Text(
              localDevice?.name ?? '未知设备',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: const Icon(Icons.devices, size: 18),
                  label: Text(localDevice?.platform ?? ''),
                ),
                Chip(
                  avatar: const Icon(Icons.lan, size: 18),
                  label: Text('端口 ${port ?? '-'}'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const _InfoBanner(
              icon: Icons.verified_user_outlined,
              text: '应用保持前台打开时，可发现并接收同局域网设备传输。',
              tone: _BannerTone.neutral,
            ),
          ],
        ],
      ),
    );
  }
}

class _DevicesPanel extends StatelessWidget {
  const _DevicesPanel({
    required this.devices,
    required this.loading,
    required this.onSendFile,
    required this.onSendFolder,
    required this.onSendText,
    required this.onSendClipboard,
  });

  final List<DeviceInfo> devices;
  final bool loading;
  final void Function(DeviceInfo device) onSendFile;
  final void Function(DeviceInfo device) onSendFolder;
  final void Function(DeviceInfo device) onSendText;
  final void Function(DeviceInfo device) onSendClipboard;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.radar),
              const SizedBox(width: 10),
              Text('附近设备', style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              Text('${devices.length}'),
            ],
          ),
          const SizedBox(height: 16),
          if (loading)
            const _EmptyState(
              icon: Icons.sync,
              title: '正在启动发现服务',
              message: '设备会在同一局域网内自动出现。',
            )
          else if (devices.isEmpty)
            const _EmptyState(
              icon: Icons.wifi_tethering_off,
              title: '还没有发现设备',
              message: '确认另一台设备已打开 LinkAll，并连接到同一个局域网。',
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemBuilder: (context, index) {
                  final device = devices[index];
                  return _DeviceTile(
                    device: device,
                    onSendFile: onSendFile,
                    onSendFolder: onSendFolder,
                    onSendText: onSendText,
                    onSendClipboard: onSendClipboard,
                  );
                },
                separatorBuilder: (context, index) => const Divider(height: 18),
                itemCount: devices.length,
              ),
            ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.onSendFile,
    required this.onSendFolder,
    required this.onSendText,
    required this.onSendClipboard,
  });

  final DeviceInfo device;
  final void Function(DeviceInfo device) onSendFile;
  final void Function(DeviceInfo device) onSendFolder;
  final void Function(DeviceInfo device) onSendText;
  final void Function(DeviceInfo device) onSendClipboard;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(child: Icon(_platformIcon(device.platform))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${device.platform} · ${device.address}:${device.port}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => onSendFile(device),
              icon: const Icon(Icons.description_outlined),
              label: const Text('文件'),
            ),
            OutlinedButton.icon(
              onPressed: () => onSendFolder(device),
              icon: const Icon(Icons.folder_zip_outlined),
              label: const Text('文件夹'),
            ),
            OutlinedButton.icon(
              onPressed: () => onSendText(device),
              icon: const Icon(Icons.notes_outlined),
              label: const Text('文本'),
            ),
            IconButton.outlined(
              tooltip: '发送剪贴板文本',
              onPressed: () => onSendClipboard(device),
              icon: const Icon(Icons.content_paste_go),
            ),
          ],
        ),
      ],
    );
  }
}

class _TransfersPanel extends StatelessWidget {
  const _TransfersPanel({required this.records});

  final List<TransferRecord> records;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.swap_vert),
              const SizedBox(width: 10),
              Text('传输', style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
          const SizedBox(height: 16),
          if (records.isEmpty)
            const _EmptyState(
              icon: Icons.inbox_outlined,
              title: '暂无传输',
              message: '选择附近设备后即可发送文件、文件夹或文本。',
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemBuilder: (context, index) {
                  return _TransferTile(record: records[index]);
                },
                separatorBuilder: (context, index) => const Divider(height: 18),
                itemCount: records.length,
              ),
            ),
        ],
      ),
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.record});

  final TransferRecord record;

  @override
  Widget build(BuildContext context) {
    final color = _statusColor(context, record.status);
    final icon = record.direction == TransferDirection.outgoing
        ? Icons.north_east
        : Icons.south_west;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.12),
          foregroundColor: color,
          child: Icon(icon),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      record.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _statusLabel(record.status),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${record.direction == TransferDirection.outgoing ? '发送给' : '来自'} ${record.peerName} · ${record.kind.label} · ${formatBytes(record.size)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (record.status == TransferStatus.transferring ||
                  record.status == TransferStatus.waiting)
                LinearProgressIndicator(
                  value: record.status == TransferStatus.waiting
                      ? null
                      : record.progress,
                ),
              if (record.message != null) ...[
                const SizedBox(height: 6),
                Text(
                  record.message!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _TextPayloadDialog extends StatefulWidget {
  const _TextPayloadDialog();

  @override
  State<_TextPayloadDialog> createState() => _TextPayloadDialogState();
}

class _TextPayloadDialogState extends State<_TextPayloadDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('发送文本'),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _controller,
          minLines: 5,
          maxLines: 10,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入要发送的文本',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('发送'),
        ),
      ],
    );
  }
}

class _DialogLine extends StatelessWidget {
  const _DialogLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 120),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: child,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

enum _BannerTone { neutral, error }

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({
    required this.icon,
    required this.text,
    required this.tone,
  });

  final IconData icon;
  final String text;
  final _BannerTone tone;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = tone == _BannerTone.error
        ? colorScheme.error
        : colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

IconData _platformIcon(String platform) {
  final normalized = platform.toLowerCase();
  if (normalized.contains('android')) {
    return Icons.android;
  }
  if (normalized.contains('windows')) {
    return Icons.desktop_windows;
  }
  if (normalized.contains('linux')) {
    return Icons.computer;
  }
  return Icons.devices;
}

String _statusLabel(TransferStatus status) {
  switch (status) {
    case TransferStatus.waiting:
      return '等待';
    case TransferStatus.transferring:
      return '传输中';
    case TransferStatus.success:
      return '完成';
    case TransferStatus.rejected:
      return '已拒绝';
    case TransferStatus.failed:
      return '失败';
    case TransferStatus.canceled:
      return '已取消';
  }
}

Color _statusColor(BuildContext context, TransferStatus status) {
  final colorScheme = Theme.of(context).colorScheme;
  switch (status) {
    case TransferStatus.success:
      return Colors.green;
    case TransferStatus.rejected:
    case TransferStatus.failed:
    case TransferStatus.canceled:
      return colorScheme.error;
    case TransferStatus.waiting:
      return colorScheme.tertiary;
    case TransferStatus.transferring:
      return colorScheme.primary;
  }
}

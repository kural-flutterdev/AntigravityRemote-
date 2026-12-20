import 'dart:convert';
import 'dart:typed_data';

class HostProfile {
  final String id;
  final String name;
  final String baseUrl;
  final String token;
  final DateTime lastConnectedAt;

  const HostProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.token,
    required this.lastConnectedAt,
  });

  factory HostProfile.fromJson(Map<String, dynamic> json) {
    return HostProfile(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Antigravity PC',
      baseUrl: json['baseUrl']?.toString() ?? '',
      token: json['token']?.toString() ?? '',
      lastConnectedAt: DateTime.tryParse(json['lastConnectedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'token': token,
        'lastConnectedAt': lastConnectedAt.toIso8601String(),
      };
}

class DiscoveredHost {
  final String name;
  final List<String> hosts;
  final int port;
  final bool sidecarConnected;
  final DateTime seenAt;

  const DiscoveredHost({
    required this.name,
    required this.hosts,
    required this.port,
    required this.sidecarConnected,
    required this.seenAt,
  });

  factory DiscoveredHost.fromJson(Map<String, dynamic> json) {
    final rawHosts = (json['hosts'] as List?)?.map((e) => e.toString()).toList() ?? [];
    return DiscoveredHost(
      name: json['name']?.toString() ?? 'Antigravity PC',
      hosts: rawHosts,
      port: int.tryParse(json['port']?.toString() ?? '') ?? 8787,
      sidecarConnected: json['sidecarConnected'] == true,
      seenAt: DateTime.now(),
    );
  }

  String get primaryHost => hosts.isNotEmpty ? hosts.first : '127.0.0.1';
  String get key => '$name:$port:${hosts.join(",")}';
}

class QrPairingPayload {
  final String name;
  final List<String> hosts;
  final int port;
  final String pin;
  final String pairingSecret;

  const QrPairingPayload({
    required this.name,
    required this.hosts,
    required this.port,
    required this.pin,
    required this.pairingSecret,
  });

  static QrPairingPayload? tryParse(String raw) {
    try {
      final cleaned = raw.replaceFirst(RegExp(r'^\uFEFF'), '').trim();
      if (cleaned.isEmpty) return null;
      final decoded = jsonDecode(cleaned);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['service'] != 'antigravity-remote') return null;
      final pin = decoded['pin']?.toString().trim() ?? '';
      final pairingSecret = decoded['pairingSecret']?.toString().trim() ?? '';
      if (pin.isEmpty && pairingSecret.isEmpty) return null;
      final hosts = (decoded['hosts'] as List?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          [];
      return QrPairingPayload(
        name: decoded['name']?.toString() ?? 'Antigravity PC',
        hosts: hosts,
        port: int.tryParse(decoded['port']?.toString() ?? '') ?? 8787,
        pin: pin,
        pairingSecret: pairingSecret,
      );
    } catch (_) {
      return null;
    }
  }
}

class AgentConversation {
  final String id;
  final String title;
  final String summary;
  final String runState;
  final String projectId;
  final String? projectName;
  final DateTime? updateTime;
  final DateTime? createTime;
  final bool pinned;
  final bool starred;
  final bool archived;
  final List<String> tags;

  const AgentConversation({
    required this.id,
    required this.title,
    required this.summary,
    required this.runState,
    required this.projectId,
    this.projectName,
    this.updateTime,
    this.createTime,
    this.pinned = false,
    this.starred = false,
    this.archived = false,
    this.tags = const [],
  });

  bool get isRunning => runState == 'RUN_STATE_RUNNING';

  factory AgentConversation.fromJson(Map<String, dynamic> json) {
    final annotations = json['annotations'] as Map<String, dynamic>?;
    final state = json['state'] as Map<String, dynamic>?;
    final metadata = json['metadata'] as Map<String, dynamic>?;

    final rawTitle = json['title'] ?? annotations?['title'] ?? state?['summary'] ?? json['summary'];
    final rawSummary = json['summary'] ?? state?['summary'] ?? '';
    final rawRunState = json['runState'] ?? state?['runState'] ?? 'RUN_STATE_IDLE';
    final rawUpdate = json['updateTime'] ?? state?['updateTime'];
    final rawCreate = json['createTime'] ?? metadata?['createTime'];
    final rawProject = json['projectId'] ?? metadata?['projectId'] ?? 'outside-of-project';
    final rawProjectName = json['projectName']?.toString();
    final rawTags = json['tags'] ?? annotations?['tags'];

    return AgentConversation(
      id: json['id']?.toString() ?? '',
      title: (rawTitle?.toString().trim().isNotEmpty == true)
          ? rawTitle.toString().trim()
          : 'Untitled session',
      summary: rawSummary?.toString() ?? '',
      runState: rawRunState.toString(),
      projectId: rawProject.toString(),
      projectName: (rawProjectName != null && rawProjectName.trim().isNotEmpty)
          ? rawProjectName.trim()
          : null,
      updateTime: rawUpdate != null ? DateTime.tryParse(rawUpdate.toString()) : null,
      createTime: rawCreate != null ? DateTime.tryParse(rawCreate.toString()) : null,
      pinned: json['pinned'] == true || annotations?['pinned'] == true,
      starred: json['starred'] == true || annotations?['starred'] == true,
      archived: json['archived'] == true || annotations?['archived'] == true,
      tags: (rawTags as List?)?.map((e) => e.toString()).toList() ?? const [],
    );
  }
}

class TimelineStep {
  final String id;
  final int stepIndex;
  final String kind; // user, thought, tool, assistant, error, system
  final String status;
  final DateTime? createdAt;
  final String? model;
  final String? text;
  final String? name;
  final Map<String, dynamic>? args;
  final String? output;
  final TokenUsage? usage;

  const TimelineStep({
    required this.id,
    required this.stepIndex,
    required this.kind,
    required this.status,
    this.createdAt,
    this.model,
    this.text,
    this.name,
    this.args,
    this.output,
    this.usage,
  });

  factory TimelineStep.fromJson(Map<String, dynamic> json) {
    return TimelineStep(
      id: json['id']?.toString() ?? '',
      stepIndex: int.tryParse(json['stepIndex']?.toString() ?? '') ?? 0,
      kind: json['kind']?.toString() ?? 'system',
      status: json['status']?.toString() ?? 'DONE',
      createdAt: json['createdAt'] != null ? DateTime.tryParse(json['createdAt'].toString()) : null,
      model: json['model']?.toString(),
      text: json['text']?.toString(),
      name: json['name']?.toString(),
      args: json['args'] is Map<String, dynamic> ? json['args'] as Map<String, dynamic> : null,
      output: json['output']?.toString(),
      usage: json['usage'] is Map<String, dynamic>
          ? TokenUsage.fromJson(json['usage'] as Map<String, dynamic>)
          : null,
    );
  }
}

class TokenUsage {
  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;

  const TokenUsage({
    required this.inputTokens,
    required this.outputTokens,
    required this.cacheReadTokens,
  });

  factory TokenUsage.fromJson(Map<String, dynamic> json) {
    return TokenUsage(
      inputTokens: int.tryParse(json['inputTokens']?.toString() ?? '') ?? 0,
      outputTokens: int.tryParse(json['outputTokens']?.toString() ?? '') ?? 0,
      cacheReadTokens: int.tryParse(json['cacheReadTokens']?.toString() ?? '') ?? 0,
    );
  }
}

class ArtifactItem {
  final String name;
  final String relPath;
  final int size;
  final DateTime? updatedAt;
  final bool isImage;

  const ArtifactItem({
    required this.name,
    required this.relPath,
    required this.size,
    this.updatedAt,
    required this.isImage,
  });

  factory ArtifactItem.fromJson(Map<String, dynamic> json) {
    return ArtifactItem(
      name: json['name']?.toString() ?? '',
      relPath: json['relPath']?.toString() ?? '',
      size: int.tryParse(json['size']?.toString() ?? '') ?? 0,
      updatedAt: json['updatedAt'] != null ? DateTime.tryParse(json['updatedAt'].toString()) : null,
      isImage: json['isImage'] == true,
    );
  }
}

class ProjectWorkspace {
  final String id;
  final String name;
  final String path;
  final bool exists;
  final String source;

  const ProjectWorkspace({
    required this.id,
    required this.name,
    required this.path,
    required this.exists,
    required this.source,
  });

  factory ProjectWorkspace.fromJson(Map<String, dynamic> json) {
    return ProjectWorkspace(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Workspace',
      path: json['path']?.toString() ?? '',
      exists: json['exists'] != false,
      source: json['source']?.toString() ?? 'antigravity',
    );
  }
}

class ModelOption {
  final String id;
  final String label;
  final String tier;

  const ModelOption({
    required this.id,
    required this.label,
    required this.tier,
  });

  factory ModelOption.fromJson(Map<String, dynamic> json) {
    return ModelOption(
      id: json['id']?.toString() ?? 'gemini-4-hydrogen-xhigh',
      label: json['label']?.toString() ?? json['id']?.toString() ?? 'Gemini 4 Hydrogen (XHigh)',
      tier: json['tier']?.toString() ?? 'fast',
    );
  }
}

class ScreenFrame {
  final Uint8List jpegBytes;
  final int width;
  final int height;
  final String target;
  final String windowTitle;
  final bool fallback;
  final int ts;

  const ScreenFrame({
    required this.jpegBytes,
    required this.width,
    required this.height,
    required this.target,
    required this.windowTitle,
    required this.fallback,
    required this.ts,
  });

  static ScreenFrame? tryDecodeBinary(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0x53) return null;
    final metaLen = (bytes[1] << 8) | bytes[2];
    if (bytes.length < 3 + metaLen) return null;
    try {
      final metaJson = utf8.decode(bytes.sublist(3, 3 + metaLen));
      final meta = jsonDecode(metaJson) as Map<String, dynamic>;
      final jpeg = bytes.sublist(3 + metaLen);
      return ScreenFrame(
        jpegBytes: jpeg,
        width: int.tryParse(meta['width']?.toString() ?? '') ?? 0,
        height: int.tryParse(meta['height']?.toString() ?? '') ?? 0,
        target: meta['target']?.toString() ?? 'antigravity',
        windowTitle: meta['windowTitle']?.toString() ?? 'Desktop',
        fallback: meta['fallback'] == true,
        ts: int.tryParse(meta['ts']?.toString() ?? '') ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

class GitWorkspaceStatus {
  final String workspacePath;
  final bool isGitRepo;
  final String? branch;
  final int changedCount;
  final List<GitChange> changes;
  final List<String> recentCommits;

  const GitWorkspaceStatus({
    required this.workspacePath,
    required this.isGitRepo,
    this.branch,
    required this.changedCount,
    required this.changes,
    required this.recentCommits,
  });

  factory GitWorkspaceStatus.fromJson(Map<String, dynamic> json) {
    return GitWorkspaceStatus(
      workspacePath: json['workspacePath']?.toString() ?? '',
      isGitRepo: json['isGitRepo'] == true,
      branch: json['branch']?.toString(),
      changedCount: int.tryParse(json['changedCount']?.toString() ?? '') ?? 0,
      changes: ((json['changes'] as List?) ?? [])
          .map((e) => GitChange.fromJson(e as Map<String, dynamic>))
          .toList(),
      recentCommits: ((json['recentCommits'] as List?) ?? [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class GitChange {
  final String code;
  final String path;

  const GitChange({required this.code, required this.path});

  factory GitChange.fromJson(Map<String, dynamic> json) {
    return GitChange(
      code: json['code']?.toString() ?? '??',
      path: json['path']?.toString() ?? '',
    );
  }
}

class WorkspaceEntry {
  final String name;
  final String relPath;
  final bool isDirectory;
  final int size;

  const WorkspaceEntry({
    required this.name,
    required this.relPath,
    required this.isDirectory,
    required this.size,
  });

  factory WorkspaceEntry.fromJson(Map<String, dynamic> json) {
    return WorkspaceEntry(
      name: json['name']?.toString() ?? '',
      relPath: json['relPath']?.toString() ?? '',
      isDirectory: json['isDirectory'] == true,
      size: int.tryParse(json['size']?.toString() ?? '') ?? 0,
    );
  }
}

class SystemTelemetry {
  final String hostname;
  final String platform;
  final int cpuCores;
  final int memoryUsedMb;
  final int memoryTotalMb;
  final int memoryPercent;
  final List<Map<String, dynamic>> adbDevices;

  const SystemTelemetry({
    required this.hostname,
    required this.platform,
    required this.cpuCores,
    required this.memoryUsedMb,
    required this.memoryTotalMb,
    required this.memoryPercent,
    required this.adbDevices,
  });

  factory SystemTelemetry.fromJson(Map<String, dynamic> json) {
    return SystemTelemetry(
      hostname: json['hostname']?.toString() ?? '-',
      platform: json['platform']?.toString() ?? '-',
      cpuCores: int.tryParse(json['cpuCores']?.toString() ?? '') ?? 0,
      memoryUsedMb: int.tryParse(json['memoryUsedMb']?.toString() ?? '') ?? 0,
      memoryTotalMb: int.tryParse(json['memoryTotalMb']?.toString() ?? '') ?? 0,
      memoryPercent: int.tryParse(json['memoryPercent']?.toString() ?? '') ?? 0,
      adbDevices: ((json['adbDevices'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .toList(),
    );
  }
}

class PendingAttachment {
  final String name;
  final Uint8List bytes;
  final String mimeType;
  final bool isImage;

  const PendingAttachment({
    required this.name,
    required this.bytes,
    required this.mimeType,
    required this.isImage,
  });

  int get size => bytes.length;

  static bool isImageFilename(String filename) {
    final lower = filename.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif');
  }

  static String inferMimeType(String filename, {bool? isImageHint}) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.heif')) return 'image/heif';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.json')) return 'application/json';
    if (lower.endsWith('.md')) return 'text/markdown';
    if (lower.endsWith('.txt') || lower.endsWith('.log')) return 'text/plain';
    if (lower.endsWith('.csv')) return 'text/csv';
    if (isImageHint == true) return 'image/jpeg';
    return 'application/octet-stream';
  }
}

class UploadedAttachment {
  final String id;
  final String savedName;
  final String name;
  final String path;
  final int size;
  final String mimeType;
  final bool isImage;
  final String url;

  const UploadedAttachment({
    required this.id,
    required this.savedName,
    required this.name,
    required this.path,
    required this.size,
    required this.mimeType,
    required this.isImage,
    required this.url,
  });

  factory UploadedAttachment.fromJson(Map<String, dynamic> json) {
    return UploadedAttachment(
      id: json['id']?.toString() ?? json['savedName']?.toString() ?? '',
      savedName: json['savedName']?.toString() ?? json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'file',
      path: json['path']?.toString() ?? '',
      size: int.tryParse(json['size']?.toString() ?? '') ?? 0,
      mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
      isImage: json['isImage'] == true,
      url: json['url']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'savedName': savedName,
        'name': name,
        'mimeType': mimeType,
        'size': size,
        'isImage': isImage,
      };
}

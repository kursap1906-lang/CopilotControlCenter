import 'dart:ui' show Color;

enum WorkspaceStatusTone {
  queued,
  running,
  review,
  approved,
  blocked,
  inactive,
  unknown,
}

WorkspaceStatusTone workspaceStatusTone(String status) => switch (status) {
  'TODO' || 'PENDING' || 'PLANNED' || 'QUEUED' => WorkspaceStatusTone.queued,
  'IN_PROGRESS' || 'RUNNING' || 'TESTING' => WorkspaceStatusTone.running,
  'WAITING_APPROVAL' => WorkspaceStatusTone.review,
  'COMPLETED' ||
  'APPROVED' ||
  'PUSHED' ||
  'PR_OPENED' => WorkspaceStatusTone.approved,
  'BLOCKED' ||
  'FAILED' ||
  'ERROR' ||
  'CHANGES_REQUESTED' ||
  'REJECTED' => WorkspaceStatusTone.blocked,
  'IDLE' || 'PAUSED' || 'CANCELLED' => WorkspaceStatusTone.inactive,
  _ => WorkspaceStatusTone.unknown,
};

Color workspaceStatusColor(String status) =>
    switch (workspaceStatusTone(status)) {
      WorkspaceStatusTone.queued => const Color(0xFFB3261E),
      WorkspaceStatusTone.running => const Color(0xFF8A4F00),
      WorkspaceStatusTone.review => const Color(0xFF6D5E00),
      WorkspaceStatusTone.approved => const Color(0xFF146C43),
      WorkspaceStatusTone.blocked => const Color(0xFFB3261E),
      WorkspaceStatusTone.inactive ||
      WorkspaceStatusTone.unknown => const Color(0xFF5F6368),
    };

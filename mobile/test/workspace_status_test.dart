import 'package:flutter_test/flutter_test.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_status.dart';

void main() {
  test('task, subtask, stage, bot, and roadmap states share durable tones', () {
    expect(workspaceStatusTone('TODO'), WorkspaceStatusTone.queued);
    expect(workspaceStatusTone('PLANNED'), WorkspaceStatusTone.queued);
    expect(workspaceStatusTone('IN_PROGRESS'), WorkspaceStatusTone.running);
    expect(workspaceStatusTone('TESTING'), WorkspaceStatusTone.running);
    expect(workspaceStatusTone('WAITING_APPROVAL'), WorkspaceStatusTone.review);
    expect(workspaceStatusTone('APPROVED'), WorkspaceStatusTone.approved);
    expect(workspaceStatusTone('COMPLETED'), WorkspaceStatusTone.approved);
    expect(workspaceStatusTone('BLOCKED'), WorkspaceStatusTone.blocked);
    expect(workspaceStatusTone('ERROR'), WorkspaceStatusTone.blocked);
    expect(workspaceStatusTone('IDLE'), WorkspaceStatusTone.inactive);
    expect(workspaceStatusTone('unrecognized'), WorkspaceStatusTone.unknown);
  });
}

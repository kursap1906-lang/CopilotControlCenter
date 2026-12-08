import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/api.dart';
import 'workspace_data.dart';

typedef WorkspaceProjectBriefGeneration = ({
  String analysisId,
  String projectId,
  String generationStage,
  String status,
  String? teamId,
  String? teamName,
  String? documentMode,
  String? approvedSpecificationId,
  String? sourceAnalysisId,
  String? resumeAnalysisId,
  Map<String, dynamic>? survey,
});

WorkspaceProject? findBriefGenerationProject(
  WorkspaceData workspace,
  String projectId,
) {
  for (final project in workspace.projects) {
    if (project.id == projectId) return project;
  }
  for (final draft in workspace.drafts) {
    if (draft.id != projectId) continue;
    return (
      id: draft.id,
      name: draft.name,
      projectType: draft.projectType,
      description: draft.description,
      repository: draft.repository,
      mainGithubAccountId: draft.mainGithubAccountId,
      brief: draft.brief,
      repositoryContext: draft.repositoryContext,
      isWorking: false,
      files: draft.files,
      documents: const <WorkspaceDocument>[],
      tasks: draft.tasks,
    );
  }
  return null;
}

class WorkspaceProjectBriefGenerationController {
  WorkspaceProjectBriefGenerationController({
    required this.api,
    required this.userId,
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage();

  final ApiClient api;
  final String? userId;
  final FlutterSecureStorage _storage;

  String? get _storageKey {
    final id = userId;
    if (id == null || id.isEmpty) return null;
    final encodedUserId = base64Url.encode(utf8.encode(id)).replaceAll('=', '');
    return 'control_center.active_project_brief_generation.$encodedUserId';
  }

  Future<List<WorkspaceProjectBriefGeneration>> recoverAll() async {
    final response = await api.request('/workspace/project-brief/pending');
    final items = response['generations'];
    if (items is! List) {
      throw const FormatException(
        'Serwer nie zwrócił listy projektów do dokończenia.',
      );
    }
    return items.map((item) {
      if (item is! Map<String, dynamic> ||
          item['analysis'] is! Map<String, dynamic> ||
          item['recovery'] is! Map<String, dynamic>) {
        throw const FormatException(
          'Nieprawidłowy projekt na liście generowania.',
        );
      }
      final analysis = item['analysis'] as Map<String, dynamic>;
      final recovery = item['recovery'] as Map<String, dynamic>;
      if (analysis['id'] is! String ||
          analysis['projectId'] is! String ||
          analysis['status'] is! String ||
          !const {
            'generate',
            'specification',
          }.contains(recovery['generationStage'])) {
        throw const FormatException('Nieprawidłowe dane generowania projektu.');
      }
      return (
        analysisId: analysis['id'] as String,
        projectId: analysis['projectId'] as String,
        generationStage: recovery['generationStage'] as String,
        status: analysis['status'] as String,
        teamId: null,
        teamName: null,
        documentMode: recovery['documentMode'] is String
            ? recovery['documentMode'] as String
            : null,
        approvedSpecificationId: recovery['approvedSpecificationId'] is String
            ? recovery['approvedSpecificationId'] as String
            : null,
        sourceAnalysisId: recovery['sourceAnalysisId'] is String
            ? recovery['sourceAnalysisId'] as String
            : null,
        resumeAnalysisId: recovery['resumeAnalysisId'] is String
            ? recovery['resumeAnalysisId'] as String
            : null,
        survey: recovery['survey'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(recovery['survey'] as Map)
            : null,
      );
    }).toList();
  }

  Future<WorkspaceProjectBriefGeneration?> recover() async {
    final key = _storageKey;
    if (key == null) return null;
    final saved = await _storage.read(key: key);
    if (saved == null) return _discoverActiveGeneration();
    final decoded = jsonDecode(saved);
    if (decoded is! Map<String, dynamic> ||
        decoded['analysisId'] is! String ||
        decoded['projectId'] is! String ||
        !const {
          'generate',
          'specification',
        }.contains(decoded['generationStage'])) {
      await _storage.delete(key: key);
      return _discoverActiveGeneration();
    }
    final analysisId = decoded['analysisId']! as String;
    final projectId = decoded['projectId']! as String;
    final response = await api.request(
      '/workspace/analyses/${Uri.encodeComponent(analysisId)}',
    );
    final analysis = response['analysis'];
    final status = analysis is Map<String, dynamic> ? analysis['status'] : null;
    if (analysis is! Map<String, dynamic> ||
        analysis['projectId'] != projectId ||
        !_isPersistableStatus(status)) {
      await _storage.delete(key: key);
      return _discoverActiveGeneration();
    }
    final generation = (
      analysisId: analysisId,
      projectId: projectId,
      generationStage: decoded['generationStage']! as String,
      status: status! as String,
      teamId: decoded['teamId'] is String ? decoded['teamId']! as String : null,
      teamName: decoded['teamName'] is String
          ? decoded['teamName']! as String
          : null,
      documentMode: decoded['documentMode'] is String
          ? decoded['documentMode']! as String
          : null,
      approvedSpecificationId: decoded['approvedSpecificationId'] is String
          ? decoded['approvedSpecificationId']! as String
          : null,
      sourceAnalysisId: decoded['sourceAnalysisId'] is String
          ? decoded['sourceAnalysisId']! as String
          : null,
      resumeAnalysisId: decoded['resumeAnalysisId'] is String
          ? decoded['resumeAnalysisId']! as String
          : null,
      survey: decoded['survey'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded['survey']! as Map)
          : null,
    );
    await update(generation);
    return generation;
  }

  Future<WorkspaceProjectBriefGeneration?> _discoverActiveGeneration() async {
    final response = await api.request('/workspace/project-brief/active');
    final analysis = response['analysis'];
    final recovery = response['recovery'];
    if (analysis is! Map<String, dynamic> ||
        recovery is! Map<String, dynamic> ||
        analysis['id'] is! String ||
        analysis['projectId'] is! String ||
        !_isPersistableStatus(analysis['status']) ||
        !const {
          'generate',
          'specification',
        }.contains(recovery['generationStage'])) {
      return null;
    }
    final generation = (
      analysisId: analysis['id']! as String,
      projectId: analysis['projectId']! as String,
      generationStage: recovery['generationStage']! as String,
      status: analysis['status']! as String,
      teamId: null,
      teamName: null,
      documentMode: recovery['documentMode'] is String
          ? recovery['documentMode']! as String
          : null,
      approvedSpecificationId: recovery['approvedSpecificationId'] is String
          ? recovery['approvedSpecificationId']! as String
          : null,
      sourceAnalysisId: recovery['sourceAnalysisId'] is String
          ? recovery['sourceAnalysisId']! as String
          : null,
      resumeAnalysisId: recovery['resumeAnalysisId'] is String
          ? recovery['resumeAnalysisId']! as String
          : null,
      survey: recovery['survey'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(recovery['survey']! as Map)
          : null,
    );
    await update(generation);
    return generation;
  }

  Future<void> update(WorkspaceProjectBriefGeneration? generation) async {
    final key = _storageKey;
    if (key == null) return;
    if (generation == null || !_isPersistableStatus(generation.status)) {
      await _storage.delete(key: key);
      return;
    }
    await _storage.write(
      key: key,
      value: jsonEncode({
        'analysisId': generation.analysisId,
        'projectId': generation.projectId,
        'generationStage': generation.generationStage,
        'status': generation.status,
        'teamId': generation.teamId,
        'teamName': generation.teamName,
        'documentMode': generation.documentMode,
        'approvedSpecificationId': generation.approvedSpecificationId,
        'sourceAnalysisId': generation.sourceAnalysisId,
        'resumeAnalysisId': generation.resumeAnalysisId,
        'survey': generation.survey,
      }),
    );
  }

  bool _isPersistableStatus(Object? status) =>
      status == 'QUEUED' ||
      status == 'RUNNING' ||
      status == 'PAUSED' ||
      status == 'UNKNOWN' ||
      status == 'COMPLETED';
}

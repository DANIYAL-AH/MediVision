import 'package:flutter/foundation.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';

/// Exact Wallet section strings from the backend (`WalletSection`).
enum WalletSection {
  myMedicines('MyMedicines', 'My Medicines'),
  allergies('Allergies', 'Allergies'),
  appointments('Appointments', 'Appointments'),
  healthHistory('HealthHistory', 'Health History'),
  emergencyProfile('EmergencyProfile', 'Emergency Profile'),
  prescriptionImages('PrescriptionImages', 'Prescription Images');

  const WalletSection(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static WalletSection fromApi(String? value) {
    for (final section in WalletSection.values) {
      if (section.apiValue == value) {
        return section;
      }
    }
    throw FormatException('Unknown wallet section: $value');
  }
}

/// Exact caregiver link statuses from the backend (`LinkStatus`).
enum LinkStatus {
  pending('Pending', 'Pending'),
  active('Active', 'Active'),
  declined('Declined', 'Declined'),
  cancelled('Cancelled', 'Cancelled'),
  expired('Expired', 'Expired'),
  revoked('Revoked', 'Revoked'),
  removed('Removed', 'Removed');

  const LinkStatus(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static LinkStatus fromApi(String? value) {
    for (final status in LinkStatus.values) {
      if (status.apiValue == value) {
        return status;
      }
    }
    throw FormatException('Unknown link status: $value');
  }
}

/// Patient or caregiver summary embedded inside `GET /links` responses.
@immutable
class LinkParty {
  const LinkParty({
    required this.accountId,
    required this.name,
    this.email,
  });

  final String accountId;
  final String name;
  final String? email;

  factory LinkParty.fromJson(Map<String, dynamic> json) {
    return LinkParty(
      accountId: (json['account_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      email: json['email'] as String?,
    );
  }
}

/// Per-section view/edit permission entry (`FR-09`).
///
/// Enforces that Edit implies View (`canEdit == true` => `canView == true`).
@immutable
class SectionPermission {
  const SectionPermission({
    required this.section,
    required bool canView,
    required this.canEdit,
  }) : canView = canEdit ? true : canView;

  final WalletSection section;
  final bool canView;
  final bool canEdit;

  SectionPermission withToggledView(bool enabled) {
    return SectionPermission(
      section: section,
      canView: enabled,
      canEdit: enabled ? canEdit : false,
    );
  }

  SectionPermission withToggledEdit(bool enabled) {
    return SectionPermission(
      section: section,
      canView: enabled ? true : canView,
      canEdit: enabled,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'section': section.apiValue,
      'can_view': canEdit ? true : canView,
      'can_edit': canEdit,
    };
  }

  factory SectionPermission.fromJson(Map<String, dynamic> json) {
    final canEdit = (json['can_edit'] as bool?) ?? false;
    final canView = (json['can_view'] as bool?) ?? false;
    return SectionPermission(
      section: WalletSection.fromApi(json['section'] as String?),
      canView: canEdit ? true : canView,
      canEdit: canEdit,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SectionPermission &&
            other.section == section &&
            other.canView == canView &&
            other.canEdit == canEdit;
  }

  @override
  int get hashCode => Object.hash(section, canView, canEdit);
}

/// Caregiver link returned by `/links` endpoints.
@immutable
class CaregiverLink {
  const CaregiverLink({
    required this.linkId,
    required this.status,
    required this.arrangement,
    required this.expiresAt,
    required this.patient,
    required this.caregiver,
    required this.permissions,
    required this.notificationsEnabled,
  });

  final String linkId;
  final LinkStatus status;
  final String arrangement;
  final String? expiresAt;
  final LinkParty patient;
  final LinkParty caregiver;
  final List<SectionPermission> permissions;
  final bool notificationsEnabled;

  /// Returns a complete 6-section permission list with defaults (`false`/`false`)
  /// for sections not yet persisted on the backend.
  List<SectionPermission> completePermissions() {
    final bySection = <WalletSection, SectionPermission>{
      for (final p in permissions) p.section: p,
    };
    return WalletSection.values
        .map(
          (WalletSection section) =>
              bySection[section] ??
              SectionPermission(
                section: section,
                canView: false,
                canEdit: false,
              ),
        )
        .toList(growable: false);
  }

  factory CaregiverLink.fromJson(Map<String, dynamic> json) {
    final rawPatient = json['patient'];
    final rawCaregiver = json['caregiver'];
    if (rawPatient is! Map<String, dynamic> ||
        rawCaregiver is! Map<String, dynamic>) {
      throw const FormatException('Missing patient or caregiver in link JSON.');
    }

    final rawPerms = json['permissions'];
    final parsedPerms = rawPerms is List<dynamic>
        ? rawPerms
            .whereType<Map<String, dynamic>>()
            .map(SectionPermission.fromJson)
            .toList(growable: false)
        : const <SectionPermission>[];

    return CaregiverLink(
      linkId: (json['link_id'] as String?) ?? '',
      status: LinkStatus.fromApi(json['status'] as String?),
      arrangement: (json['arrangement'] as String?) ?? 'PatientManaged',
      expiresAt: json['expires_at'] as String?,
      patient: LinkParty.fromJson(rawPatient),
      caregiver: LinkParty.fromJson(rawCaregiver),
      permissions: parsedPerms,
      notificationsEnabled: (json['notifications_enabled'] as bool?) ?? false,
    );
  }
}

/// Patient entry returned by `GET /patients`, `POST /patient-profiles`, and `PUT /patients/{id}/profile`.
@immutable
class PatientSummary {
  const PatientSummary({
    required this.patientId,
    required this.name,
    required this.arrangement,
    required this.linkId,
    this.permissions = const <SectionPermission>[],
    this.features,
    this.dateOfBirth,
    this.timezone = AppConfig.defaultTimezone,
  });

  final String patientId;
  final String name;
  final String arrangement;
  final String linkId;
  final List<SectionPermission> permissions;
  final Map<String, bool>? features;
  final String? dateOfBirth;
  final String timezone;

  bool get isCaregiverCreated => arrangement == 'CaregiverCreated';

  bool canViewSection(WalletSection section) {
    if (isCaregiverCreated) {
      return true;
    }
    for (final perm in permissions) {
      if (perm.section == section) {
        return perm.canView || perm.canEdit;
      }
    }
    return false;
  }

  bool canEditSection(WalletSection section) {
    if (isCaregiverCreated) {
      return true;
    }
    for (final perm in permissions) {
      if (perm.section == section) {
        return perm.canEdit;
      }
    }
    return false;
  }

  List<WalletSection> get viewableSections => WalletSection.values
      .where(canViewSection)
      .toList(growable: false);

  List<AppFeature> get enabledFeatures {
    final map = features;
    if (map == null) {
      return const <AppFeature>[];
    }
    return AppFeature.values
        .where((AppFeature feature) => map[feature.apiValue] == true)
        .toList(growable: false);
  }

  PatientSummary copyWith({
    String? name,
    List<SectionPermission>? permissions,
    Map<String, bool>? features,
    String? dateOfBirth,
    String? timezone,
  }) {
    return PatientSummary(
      patientId: patientId,
      name: name ?? this.name,
      arrangement: arrangement,
      linkId: linkId,
      permissions: permissions ?? this.permissions,
      features: features ?? this.features,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      timezone: timezone ?? this.timezone,
    );
  }

  factory PatientSummary.fromListJson(Map<String, dynamic> json) {
    final rawFeatures = json['features'];
    Map<String, bool>? parsedFeatures;
    if (rawFeatures is Map<String, dynamic>) {
      parsedFeatures = <String, bool>{
        for (final entry in rawFeatures.entries)
          if (entry.value is bool) entry.key: entry.value as bool,
      };
    }

    final rawPerms = json['permissions'];
    final parsedPerms = rawPerms is List<dynamic>
        ? rawPerms
            .whereType<Map<String, dynamic>>()
            .map(SectionPermission.fromJson)
            .toList(growable: false)
        : const <SectionPermission>[];

    return PatientSummary(
      patientId: (json['patient_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      arrangement: (json['arrangement'] as String?) ?? 'PatientManaged',
      linkId: (json['link_id'] as String?) ?? '',
      permissions: parsedPerms,
      features: parsedFeatures,
    );
  }

  factory PatientSummary.fromCreatedJson(Map<String, dynamic> json) {
    final rawPatient = json['patient'];
    if (rawPatient is! Map<String, dynamic>) {
      throw const FormatException('Missing patient object in PatientProfileOut.');
    }
    final user = AuthUser.fromJson(rawPatient);
    final rawFeatures = json['features'];
    final parsedFeatures = <String, bool>{
      if (rawFeatures is Map<String, dynamic>)
        for (final entry in rawFeatures.entries)
          if (entry.value is bool) entry.key: entry.value as bool,
    };

    return PatientSummary(
      patientId: user.accountId,
      name: user.name,
      arrangement: 'CaregiverCreated',
      linkId: (json['link_id'] as String?) ?? '',
      features: parsedFeatures,
      dateOfBirth: user.dateOfBirth,
      timezone: user.timezone,
    );
  }
}

/// One-time pairing code returned by `POST /pairing-codes`.
@immutable
class PairingCodeInfo {
  const PairingCodeInfo({
    required this.code,
    required this.expiresAt,
  });

  final String code;
  final String expiresAt;

  factory PairingCodeInfo.fromJson(Map<String, dynamic> json) {
    return PairingCodeInfo(
      code: (json['code'] as String?) ?? '',
      expiresAt: (json['expires_at'] as String?) ?? '',
    );
  }
}

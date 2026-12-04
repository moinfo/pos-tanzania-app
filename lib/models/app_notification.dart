// The in-app notification centre.
//
// Backend: application/controllers/api/Notifications.php over
// ospos_notifications. Rows exist whether or not the push reached the
// handset, so this list is the reliable record -- the push is only a nudge.

class AppNotification {
  final int id;

  /// item_approval, low_stock, subscription_expiring, production_ready,
  /// lot_low, daily_report, test. Drives both the icon and where a tap goes.
  final String type;
  final String title;
  final String body;

  /// Same keys the push payload carries. Decoded server-side, so it arrives
  /// as a map rather than a JSON string.
  final Map<String, dynamic> data;
  final bool isRead;
  final String? createdAt;

  /// Set only when this notification belongs to a LINKED account rather
  /// than the one currently signed in (see
  /// ApiService.getLinkedNotificationSummary() /
  /// api/Notifications::linked_summary()). Null for the active account's
  /// own notifications. Marking one read must go through
  /// markLinkedNotificationRead(id, linkedPersonId) instead of the plain
  /// markNotificationRead(id), since the active session's token has no
  /// access to the linked account's tenant.
  final int? linkedPersonId;
  final String? linkedAccountLabel;

  AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.data,
    required this.isRead,
    this.createdAt,
    this.linkedPersonId,
    this.linkedAccountLabel,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    return AppNotification(
      id: json['id'] is int ? json['id'] : int.tryParse('${json['id']}') ?? 0,
      type: json['type']?.toString() ?? 'general',
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      // PHP encodes an empty map as {} but an empty array as [], so a
      // notification saved with no data can arrive as either.
      data: json['data'] is Map<String, dynamic>
          ? json['data'] as Map<String, dynamic>
          : <String, dynamic>{},
      isRead: json['is_read'] == true,
      createdAt: json['created_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'body': body,
        'data': data,
        'is_read': isRead,
        'created_at': createdAt,
        'linked_person_id': linkedPersonId,
        'linked_account_label': linkedAccountLabel,
      };

  factory AppNotification.fromCachedJson(Map<String, dynamic> json) {
    final base = AppNotification.fromJson(json);
    final linkedPersonId = json['linked_person_id'] as int?;
    final linkedAccountLabel = json['linked_account_label']?.toString();
    return linkedPersonId == null
        ? base
        : base.withLinkedAccount(linkedPersonId, linkedAccountLabel ?? '');
  }

  AppNotification withLinkedAccount(int personId, String label) {
    return AppNotification(
      id: id,
      type: type,
      title: title,
      body: body,
      data: data,
      isRead: isRead,
      createdAt: createdAt,
      linkedPersonId: personId,
      linkedAccountLabel: label,
    );
  }
}

/// One linked account's unread count + recent notifications, from
/// api/Notifications::linked_summary(). The items inside `notifications`
/// already carry linkedPersonId/linkedAccountLabel (see fromJson).
class LinkedAccountNotifications {
  final int personId;
  final int tenantId;
  final String tenantName;
  final String accountName;
  final int unreadCount;
  final List<AppNotification> notifications;

  LinkedAccountNotifications({
    required this.personId,
    required this.tenantId,
    required this.tenantName,
    required this.accountName,
    required this.unreadCount,
    required this.notifications,
  });

  factory LinkedAccountNotifications.fromJson(Map<String, dynamic> json) {
    final personId = json['person_id'] is int
        ? json['person_id'] as int
        : int.tryParse('${json['person_id']}') ?? 0;
    final tenantName = json['tenant_name']?.toString() ?? '';
    return LinkedAccountNotifications(
      personId: personId,
      tenantId: json['tenant_id'] is int
          ? json['tenant_id'] as int
          : int.tryParse('${json['tenant_id']}') ?? 0,
      tenantName: tenantName,
      accountName: json['account_name']?.toString() ?? '',
      unreadCount: json['unread_count'] is int
          ? json['unread_count'] as int
          : int.tryParse('${json['unread_count']}') ?? 0,
      notifications: (json['notifications'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map((j) => AppNotification.fromJson(j).withLinkedAccount(personId, tenantName))
              .toList() ??
          [],
    );
  }
}

class LinkedNotificationSummary {
  final List<LinkedAccountNotifications> accounts;
  final int totalUnread;

  LinkedNotificationSummary({required this.accounts, required this.totalUnread});

  factory LinkedNotificationSummary.fromJson(Map<String, dynamic> json) {
    return LinkedNotificationSummary(
      accounts: (json['accounts'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(LinkedAccountNotifications.fromJson)
              .toList() ??
          [],
      totalUnread: json['total_unread'] is int
          ? json['total_unread'] as int
          : int.tryParse('${json['total_unread']}') ?? 0,
    );
  }
}

class NotificationListResponse {
  final List<AppNotification> notifications;
  final int unreadCount;

  NotificationListResponse({
    required this.notifications,
    required this.unreadCount,
  });

  factory NotificationListResponse.fromJson(Map<String, dynamic> json) {
    return NotificationListResponse(
      notifications: (json['notifications'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(AppNotification.fromJson)
              .toList() ??
          [],
      unreadCount: json['unread_count'] is int
          ? json['unread_count']
          : int.tryParse('${json['unread_count']}') ?? 0,
    );
  }
}

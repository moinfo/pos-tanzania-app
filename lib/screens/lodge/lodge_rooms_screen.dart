import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/lodge.dart';
import '../../models/permission_model.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/permission_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';
import '../../utils/formatters.dart';
import 'lodge_maintenance_screen.dart';
import 'lodge_theme.dart';

/// `GET lodge/rooms` + add/edit/delete + status change + maintenance --
/// README 3.10.
class LodgeRoomsScreen extends StatefulWidget {
  const LodgeRoomsScreen({super.key});

  @override
  State<LodgeRoomsScreen> createState() => _LodgeRoomsScreenState();
}

class _LodgeRoomsScreenState extends State<LodgeRoomsScreen> {
  final ApiService _apiService = ApiService();
  List<LodgeRoom> _rooms = [];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static const String _cacheKey = 'lodge_rooms';

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load rooms.';
        });
      }
      return;
    }

    final response = await _apiService.getLodgeRooms();
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      final rooms = response.data!;
      unawaited(offlineProvider.cacheSnapshot(
          _cacheKey, jsonEncode({'rooms': rooms.map((r) => r.toJson()).toList()})));
      setState(() {
        _isLoading = false;
        _rooms = rooms;
      });
    } else {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = response.message;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadFromCache(OfflineProvider offlineProvider) async {
    final cachedJson = await offlineProvider.getSnapshot(_cacheKey);
    if (cachedJson == null) return false;

    final data = jsonDecode(cachedJson) as Map<String, dynamic>;
    final rooms = (data['rooms'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(LodgeRoom.fromJson)
            .toList() ??
        [];
    if (mounted) {
      setState(() {
        _isLoading = false;
        _rooms = rooms;
        _errorMessage = null;
      });
    }
    return true;
  }

  Future<void> _changeStatus(LodgeRoom room) async {
    final status = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.check_circle_outline, color: AppColors.success),
              title: const Text('Vacant'),
              onTap: () => Navigator.pop(ctx, 'vacant'),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined, color: AppColors.info),
              title: const Text('Cleaning'),
              onTap: () => Navigator.pop(ctx, 'cleaning'),
            ),
            ListTile(
              leading: const Icon(Icons.build_outlined, color: Colors.grey),
              title: const Text('Maintenance'),
              onTap: () => Navigator.pop(ctx, 'maintenance'),
            ),
          ],
        ),
      ),
    );
    if (status == null) return;

    final response = await _apiService.setLodgeRoomStatus(roomId: room.roomId, status: status);
    if (!mounted) return;
    if (response.isSuccess) {
      _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.message), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> _deleteRoom(LodgeRoom room) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete room'),
        content: Text('Delete room ${room.roomNumber}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final response = await _apiService.deleteLodgeRoom(room.roomId);
    if (!mounted) return;
    if (response.isSuccess) {
      _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.message), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> _showRoomFormSheet({LodgeRoom? existing}) async {
    final numberController = TextEditingController(text: existing?.roomNumber ?? '');
    final typeController = TextEditingController(text: existing?.roomType ?? '');
    final rateController = TextEditingController(text: existing != null ? existing.rate.toStringAsFixed(0) : '');
    final occupantController = TextEditingController(text: existing?.occupant ?? '');
    final descriptionController = TextEditingController(text: existing?.description ?? '');
    String purpose = existing?.purpose ?? 'guest';

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 18,
            bottom: MediaQuery.of(context).viewInsets.bottom + 18,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(existing == null ? 'New Room' : 'Edit Room',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 14),
              TextField(
                controller: numberController,
                decoration: const InputDecoration(labelText: 'Room number *', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: typeController,
                decoration: const InputDecoration(labelText: 'Room type', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: purpose,
                decoration: const InputDecoration(labelText: 'Use', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'guest', child: Text('Guests (for sale)')),
                  DropdownMenuItem(value: 'staff', child: Text('Staff')),
                  DropdownMenuItem(value: 'office', child: Text('Office')),
                ],
                onChanged: (v) => setSheetState(() => purpose = v ?? purpose),
              ),
              const SizedBox(height: 10),
              if (purpose == 'guest')
                TextField(
                  controller: rateController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Rate per night', border: OutlineInputBorder()),
                )
              else
                TextField(
                  controller: occupantController,
                  decoration: const InputDecoration(labelText: 'Occupant name', border: OutlineInputBorder()),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: descriptionController,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Description (optional)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    if (numberController.text.trim().isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Room number is required'), backgroundColor: AppColors.error),
                      );
                      return;
                    }
                    Navigator.pop(sheetContext);
                    final response = existing == null
                        ? await _apiService.createLodgeRoom(
                            roomNumber: numberController.text.trim(),
                            roomType: typeController.text.trim().isEmpty ? null : typeController.text.trim(),
                            rate: double.tryParse(rateController.text),
                            purpose: purpose,
                            occupant: occupantController.text.trim().isEmpty ? null : occupantController.text.trim(),
                            description: descriptionController.text.trim().isEmpty ? null : descriptionController.text.trim(),
                          )
                        : await _apiService.editLodgeRoom(
                            roomId: existing.roomId,
                            roomNumber: numberController.text.trim(),
                            roomType: typeController.text.trim().isEmpty ? null : typeController.text.trim(),
                            rate: double.tryParse(rateController.text),
                            purpose: purpose,
                            occupant: occupantController.text.trim().isEmpty ? null : occupantController.text.trim(),
                            description: descriptionController.text.trim().isEmpty ? null : descriptionController.text.trim(),
                          );
                    if (!mounted) return;
                    if (response.isSuccess) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Room saved.'), backgroundColor: AppColors.success),
                      );
                      _load();
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(response.message), backgroundColor: AppColors.error),
                      );
                    }
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'occupied':
        return AppColors.error;
      case 'cleaning':
        return AppColors.info;
      case 'maintenance':
        return Colors.grey;
      default:
        return AppColors.success;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final permissions = context.watch<PermissionProvider>();

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: LodgeTheme.appBar(
        isDark: isDark,
        eyebrow: _rooms.isEmpty
            ? 'Availability'
            : '${_rooms.length} room${_rooms.length == 1 ? '' : 's'} · '
                '${_rooms.where((r) => r.status == 'occupied').length} occupied',
        title: 'Rooms',
        showStars: true,
      ),
      floatingActionButton: permissions.hasPermission(PermissionIds.lodgeRoomsAdd)
          ? LodgeFab(onPressed: () => _showRoomFormSheet(), label: 'Room')
          : null,
      body: _buildBody(isDark, permissions),
    );
  }

  Widget _buildBody(bool isDark, PermissionProvider permissions) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_errorMessage!),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Try again')),
          ],
        ),
      );
    }

    final canChangeStatus = permissions.hasPermission(PermissionIds.lodgeRoomsStatus);
    final canEdit = permissions.hasPermission(PermissionIds.lodgeRoomsEdit);
    final canSeeMaintenance = permissions.hasPermission(PermissionIds.lodgeMaintenance);
    final canDelete = permissions.hasPermission(PermissionIds.lodgeRoomsDelete);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _rooms.length,
        itemBuilder: (_, i) {
          final room = _rooms[i];
          final color = _statusColor(room.status);
          final hasMenu = (room.forSale && canChangeStatus) || canEdit || canSeeMaintenance || canDelete;

          final textColor = isDark ? AppColors.darkText : AppColors.lightText;
          final subColor = isDark ? AppColors.darkTextLight : AppColors.lightTextLight;

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkCard : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: isDark ? AppColors.darkDivider : AppColors.lightDivider),
            ),
            child: Row(
              children: [
                LodgeArchIcon(
                  background: room.forSale ? AppColors.warning : AppColors.secondary,
                  foreground: room.forSale ? AppColors.secondary : Colors.white,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(room.roomType != null && room.roomType!.isNotEmpty
                              ? '${room.roomNumber} · ${room.roomType}'
                              : room.roomNumber,
                          style: LodgeTheme.display(size: 20, weight: FontWeight.w700, color: textColor)),
                      Text(
                        room.forSale
                            ? '${Formatters.formatCurrency(room.rate)} / night'
                            : (room.occupant ?? 'Staff / office'),
                        style: LodgeTheme.body(size: 13, color: subColor),
                      ),
                      if (room.description != null && room.description!.isNotEmpty)
                        Text(room.description!,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: LodgeTheme.body(size: 12, color: subColor)),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: room.status == 'occupied'
                            ? const LodgeStatusBadge(label: 'Occupied')
                            : Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: color.withOpacity(isDark ? 0.25 : 0.12),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(room.statusLabel ?? room.status,
                                    style: LodgeTheme.body(size: 11, color: color, weight: FontWeight.w600)),
                              ),
                      ),
                    ],
                  ),
                ),
                if (hasMenu)
                  PopupMenuButton<String>(
                    onSelected: (action) {
                      switch (action) {
                        case 'status':
                          _changeStatus(room);
                          break;
                        case 'edit':
                          _showRoomFormSheet(existing: room);
                          break;
                        case 'maintenance':
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => LodgeMaintenanceScreen(room: room)),
                          ).then((_) => _load());
                          break;
                        case 'delete':
                          _deleteRoom(room);
                          break;
                      }
                    },
                    itemBuilder: (_) => [
                      if (room.forSale && canChangeStatus)
                        const PopupMenuItem(value: 'status', child: Text('Change status')),
                      if (canEdit) const PopupMenuItem(value: 'edit', child: Text('Edit room')),
                      if (canSeeMaintenance) const PopupMenuItem(value: 'maintenance', child: Text('Maintenance')),
                      if (canDelete)
                        const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: AppColors.error))),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

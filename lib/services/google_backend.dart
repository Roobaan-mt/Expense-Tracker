import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;

import '../core/config.dart';
import '../core/format.dart';
import '../models/category.dart';
import '../models/expense.dart';
import '../models/money_in.dart';
import '../models/sheet_models.dart';
import 'auth_service.dart';
import 'backend.dart';

/// Stores each expense group as a Google Sheet in the owner's Drive.
///
/// Spreadsheet layout:
///  * `Dashboard`      – formula-driven summary, readable in Google Sheets.
///  * `<Month YYYY>`   – one tab per month, created only when needed.
///  * `_Meta` (hidden) – currency, collaborator mirror, custom categories.
///
/// Per-user app state (sheets joined by link, sheets removed from the app)
/// lives in a JSON file in the user's Drive appDataFolder, so it survives
/// sign-out, reinstalling and switching devices.
class GoogleBackend implements ExpenseBackend {
  GoogleBackend(http.Client client, this.user)
      : _drive = drive.DriveApi(client),
        _sheets = sheets.SheetsApi(client);

  final AppUser user;
  final drive.DriveApi _drive;
  final sheets.SheetsApi _sheets;
  final Random _random = Random.secure();

  static const _spreadsheetMime = 'application/vnd.google-apps.spreadsheet';
  static const _registryName = 'expense_tracker_registry.json';

  _Registry? _registryCache;

  /// sheetId (spreadsheet) -> tab title -> numeric tab id.
  final Map<String, Map<String, int>> _tabIds = {};

  // ---------------------------------------------------------------- listing

  @override
  Future<List<SheetSummary>> listSheets() => _guard(() async {
        final reg = await _registry();
        final byId = <String, SheetSummary>{};

        String? pageToken;
        do {
          final res = await _drive.files.list(
            q: "appProperties has { key='${AppConfig.appPropertyKey}' and "
                "value='${AppConfig.appPropertyValue}' } and trashed = false "
                "and mimeType = '$_spreadsheetMime'",
            spaces: 'drive',
            pageSize: 100,
            pageToken: pageToken,
            $fields: 'nextPageToken,files(id,name,ownedByMe,shared,modifiedTime,'
                'owners(displayName,emailAddress),capabilities(canEdit))',
          );
          for (final f in res.files ?? <drive.File>[]) {
            byId[f.id!] = _summaryFromFile(f);
          }
          pageToken = res.nextPageToken;
        } while (pageToken != null);

        // Sheets the user joined via link (shared by someone else).
        final missing = reg.joined.keys.where((id) => !byId.containsKey(id)).toList();
        final joined = await Future.wait(missing.map((id) async {
          try {
            return await _summaryFromSheets(id);
          } catch (_) {
            return SheetSummary(
              id: id,
              name: reg.joined[id] ?? 'Unavailable spreadsheet',
              role: SheetRole.viewer,
              isShared: true,
              unavailable: true,
            );
          }
        }));
        for (final s in joined) {
          byId[s.id] = s;
        }

        final list = byId.values.where((s) => !reg.hidden.containsKey(s.id)).toList()
          ..sort((a, b) => (b.modifiedTime ?? DateTime(1970))
              .compareTo(a.modifiedTime ?? DateTime(1970)));
        return list;
      });

  @override
  Future<List<SheetSummary>> listHiddenSheets() => _guard(() async {
        final reg = await _registry();
        return reg.hidden.entries
            .map((e) => SheetSummary(id: e.key, name: e.value, role: SheetRole.viewer))
            .toList();
      });

  SheetSummary _summaryFromFile(drive.File f) {
    final owner = (f.owners?.isNotEmpty ?? false) ? f.owners!.first : null;
    final role = f.ownedByMe == true
        ? SheetRole.owner
        : (f.capabilities?.canEdit == true ? SheetRole.editor : SheetRole.viewer);
    return SheetSummary(
      id: f.id!,
      name: f.name ?? 'Untitled',
      role: role,
      ownerName: owner?.displayName ?? '',
      ownerEmail: owner?.emailAddress ?? '',
      modifiedTime: f.modifiedTime?.toLocal(),
      isShared: f.ownedByMe != true || f.shared == true,
    );
  }

  /// For sheets reachable only through the Sheets scope (joined by link).
  Future<SheetSummary> _summaryFromSheets(String id) async {
    final ss = await _sheets.spreadsheets.get(
      id,
      $fields: 'properties.title,sheets.properties(sheetId,title,index)',
    );
    _cacheTabs(id, ss);
    final meta = await _readMeta(id);
    final me = meta.members.where((m) => _sameEmail(m.email, user.email));
    final role = _sameEmail(meta.ownerEmail, user.email)
        ? SheetRole.owner
        : (me.isNotEmpty ? me.first.role : SheetRole.editor);
    final owner = meta.members.where((m) => m.role == SheetRole.owner);
    return SheetSummary(
      id: id,
      name: ss.properties?.title ?? 'Untitled',
      role: role,
      ownerEmail: meta.ownerEmail,
      ownerName: owner.isNotEmpty ? owner.first.name : '',
      isShared: true,
    );
  }

  // --------------------------------------------------------- sheet lifecycle

  @override
  Future<SheetSummary> createSheet(String name, {required String currency}) =>
      _guard(() async {
        final file = await _drive.files.create(
          drive.File()
            ..name = name
            ..mimeType = _spreadsheetMime
            ..description = 'Expense group managed by Expense Tracker'
            ..appProperties = {AppConfig.appPropertyKey: AppConfig.appPropertyValue},
          $fields: 'id,name,modifiedTime,ownedByMe,owners(displayName,emailAddress),'
              'capabilities(canEdit),shared',
        );
        final id = file.id!;
        final ss = await _sheets.spreadsheets.get(id, $fields: 'sheets.properties');
        final firstTabId = ss.sheets!.first.properties!.sheetId!;
        final metaTabId = _newTabId();

        await _sheets.spreadsheets.batchUpdate(
          sheets.BatchUpdateSpreadsheetRequest(requests: [
            sheets.Request(
              updateSheetProperties: sheets.UpdateSheetPropertiesRequest(
                properties: sheets.SheetProperties(
                  sheetId: firstTabId,
                  title: AppConfig.dashboardTab,
                  gridProperties: sheets.GridProperties(hideGridlines: true),
                ),
                fields: 'title,gridProperties.hideGridlines',
              ),
            ),
            sheets.Request(
              addSheet: sheets.AddSheetRequest(
                properties: sheets.SheetProperties(
                  sheetId: metaTabId,
                  title: AppConfig.metaTab,
                  hidden: true,
                  index: 1,
                ),
              ),
            ),
          ]),
          id,
        );
        _tabIds[id] = {AppConfig.dashboardTab: firstTabId, AppConfig.metaTab: metaTabId};

        await _writeMeta(
          id,
          SheetMeta(
            currency: currency,
            ownerEmail: user.email,
            layoutVersion: layoutVersion,
            members: [Member(email: user.email, role: SheetRole.owner, name: user.name)],
          ),
          writeHeaders: true,
        );
        await _writeSummaries(id);
        return _summaryFromFile(file);
      });

  @override
  Future<SheetSummary> joinSheet(String linkOrId) => _guard(() async {
        final id = ExpenseBackend.parseSheetId(linkOrId);
        if (id == null) {
          throw BackendException('That does not look like a Google Sheets link.');
        }
        final ss = await _sheets.spreadsheets.get(
          id,
          $fields: 'properties.title,sheets.properties(sheetId,title,index)',
        );
        final hasMeta =
            ss.sheets?.any((s) => s.properties?.title == AppConfig.metaTab) ?? false;
        if (!hasMeta) {
          throw BackendException(
              'This spreadsheet was not created by Expense Tracker, so it cannot be opened here.');
        }
        final summary = await _summaryFromSheets(id);
        final reg = await _registry();
        reg.joined[id] = summary.name;
        reg.hidden.remove(id);
        await _saveRegistry();
        return summary;
      });

  @override
  Future<void> renameSheet(String sheetId, String name) => _guard(() async {
        await _sheets.spreadsheets.batchUpdate(
          sheets.BatchUpdateSpreadsheetRequest(requests: [
            sheets.Request(
              updateSpreadsheetProperties: sheets.UpdateSpreadsheetPropertiesRequest(
                properties: sheets.SpreadsheetProperties(title: name),
                fields: 'title',
              ),
            ),
          ]),
          sheetId,
        );
        final reg = await _registry();
        if (reg.joined.containsKey(sheetId)) {
          reg.joined[sheetId] = name;
          await _saveRegistry();
        }
      });

  @override
  Future<void> removeFromApp(String sheetId) => _guard(() async {
        final reg = await _registry();
        String name = reg.joined[sheetId] ?? '';
        if (name.isEmpty) {
          try {
            final ss = await _sheets.spreadsheets.get(sheetId, $fields: 'properties.title');
            name = ss.properties?.title ?? 'Spreadsheet';
          } catch (_) {
            name = 'Spreadsheet';
          }
        }
        reg.hidden[sheetId] = name;
        await _saveRegistry();
      });

  @override
  Future<void> restoreToApp(String sheetId) => _guard(() async {
        final reg = await _registry();
        final name = reg.hidden.remove(sheetId);
        // Re-join shared sheets so they are listed even without Drive access.
        if (name != null) {
          try {
            final f = await _drive.files.get(sheetId, $fields: 'id,ownedByMe') as drive.File;
            if (f.ownedByMe != true) reg.joined[sheetId] = name;
          } catch (_) {
            reg.joined[sheetId] = name;
          }
        }
        await _saveRegistry();
      });

  @override
  Future<void> deleteSheet(String sheetId) => _guard(() async {
        // Trash rather than permanently delete: recoverable from Drive for 30 days.
        await _drive.files.update(drive.File()..trashed = true, sheetId);
        final reg = await _registry();
        reg.joined.remove(sheetId);
        reg.hidden.remove(sheetId);
        await _saveRegistry();
      });

  // ----------------------------------------------------------- sheet content

  @override
  Future<SheetData> loadSheet(String sheetId) => _guard(() => _load(sheetId));

  /// [convert]: upgrade old tab layouts first, then read again (once).
  Future<SheetData> _load(String sheetId, {bool convert = true}) async {
        final ss = await _sheets.spreadsheets.get(
          sheetId,
          $fields: 'properties.title,sheets.properties(sheetId,title,index)',
        );
        _cacheTabs(sheetId, ss);
        final monthTabs = _monthTabs(sheetId);
        final hasMoneyInTab = _tabIds[sheetId]!.containsKey(AppConfig.moneyInTab);
        final ranges = [
          "'${AppConfig.metaTab}'!A1:M500",
          for (final t in monthTabs) "${_q(t)}!A1:${Expense.letterLast}",
          if (hasMoneyInTab) "${_q(AppConfig.moneyInTab)}!A1:J",
        ];
        final res = await _sheets.spreadsheets.values.batchGet(
          sheetId,
          ranges: ranges,
          valueRenderOption: 'UNFORMATTED_VALUE',
          dateTimeRenderOption: 'SERIAL_NUMBER',
        );
        final valueRanges = res.valueRanges ?? [];
        final meta = valueRanges.isNotEmpty
            ? _parseMeta(valueRanges.first.values ?? [])
            : const SheetMeta();
        final expenses = <Expense>[];
        final idFixes = <sheets.ValueRange>[];
        var hasLegacyTabs = false;
        for (var t = 0; t < monthTabs.length && t + 1 < valueRanges.length; t++) {
          final rows = valueRanges[t + 1].values ?? <List<Object?>>[];
          if (Expense.detectLayout(rows) != SheetLayout.v3) hasLegacyTabs = true;
          expenses.addAll(Expense.parseTab(
            rows,
            newId: (r) => 'imported-${_newTabId()}-$r',
            onMissingId: (r, e) => idFixes.add(sheets.ValueRange(
              range: '${_q(monthTabs[t])}!${Expense.letterId}${r + 1}',
              values: [
                [e.id],
              ],
            )),
          ));
        }
        final moneyIn = <MoneyIn>[];
        if (hasMoneyInTab && valueRanges.length > monthTabs.length + 1) {
          final rows = valueRanges[monthTabs.length + 1].values ?? <List<Object?>>[];
          for (var r = Expense.firstDataRow - 1; r < rows.length; r++) {
            final row = rows[r];
            final hasId = row.length > MoneyIn.colId && '${row[MoneyIn.colId] ?? ''}'.trim().isNotEmpty;
            final e = MoneyIn.fromRow(row, fallbackId: 'imported-${_newTabId()}-$r');
            if (e == null) continue;
            moneyIn.add(e);
            if (!hasId) {
              idFixes.add(sheets.ValueRange(
                range: '${_q(AppConfig.moneyInTab)}!${MoneyIn.letterId}${r + 1}',
                values: [
                  [e.id],
                ],
              ));
            }
          }
          moneyIn.sort((a, b) => b.date.compareTo(a.date));
        }
        if (idFixes.isNotEmpty) {
          // Rows typed directly in Google Sheets get an ID so they can be
          // edited and deleted from the app. Ignored for viewers.
          try {
            await _sheets.spreadsheets.values.batchUpdate(
              sheets.BatchUpdateValuesRequest(valueInputOption: 'RAW', data: idFixes),
              sheetId,
            );
          } catch (_) {}
        }
        expenses.sort((a, b) {
          final c = b.date.compareTo(a.date);
          return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
        });

        final role = await _resolveRole(sheetId, meta);
        if (role.canEdit && hasLegacyTabs && convert) {
          // Old layout: convert before anything is written to it, then read
          // the converted data so IDs and categories match the sheet.
          await _applyLayout(sheetId, meta);
          return _load(sheetId, convert: false);
        } else if (role.canEdit && meta.layoutVersion < layoutVersion) {
          // Only the design is outdated: refresh it in the background.
          unawaited(_applyLayout(sheetId, meta).then((_) {}, onError: (_) {}));
        }
        return SheetData(
          summary: SheetSummary(
            id: sheetId,
            name: ss.properties?.title ?? 'Untitled',
            role: role,
            ownerEmail: meta.ownerEmail,
            isShared: meta.members.length > 1,
          ),
          meta: meta,
          expenses: expenses,
          moneyIn: moneyIn,
        );
  }

  Future<SheetRole> _resolveRole(String sheetId, SheetMeta meta) async {
    try {
      final f = await _drive.files.get(sheetId, $fields: 'ownedByMe,capabilities(canEdit)')
          as drive.File;
      if (f.ownedByMe == true) return SheetRole.owner;
      return f.capabilities?.canEdit == true ? SheetRole.editor : SheetRole.viewer;
    } catch (_) {
      // No Drive access to this file (joined by link): use the member mirror.
      if (_sameEmail(meta.ownerEmail, user.email)) return SheetRole.owner;
      for (final m in meta.members) {
        if (_sameEmail(m.email, user.email)) return m.role;
      }
      return SheetRole.editor;
    }
  }

  @override
  Future<List<String>> refreshLayout(String sheetId) =>
      _guard(() async => _applyLayout(sheetId, await _readMeta(sheetId)));

  @override
  Future<void> saveMeta(String sheetId, SheetMeta meta) => _guard(() async {
        await _writeMeta(sheetId, meta);
        // Dropdowns and the Dashboard pick the change up in the background.
        unawaited(_applyLayout(sheetId, meta).then((_) {}, onError: (_) {}));
      });

  @override
  Future<Expense> addExpense(String sheetId, Expense expense) => _guard(() async {
        final (tab, created) = await _ensureMonthTab(sheetId, expense.date);
        // Save the expense first, so it is in the sheet as soon as possible.
        await _sheets.spreadsheets.values.append(
          sheets.ValueRange(values: [expense.toRow()]),
          sheetId,
          '${_q(tab)}!A${Expense.headerRow}:${Expense.letterLast}',
          valueInputOption: 'USER_ENTERED',
          insertDataOption: 'OVERWRITE',
        );
        if (created) {
          // A new month: include it in All Expenses and the Dashboard. The
          // expense is already saved, so a failure here must not undo it;
          // "Rebuild sheet design" can repair the summaries later.
          try {
            await _writeSummaries(sheetId);
          } catch (_) {}
        }
        return expense;
      });

  @override
  Future<Expense> updateExpense(String sheetId, Expense original, Expense updated) =>
      _guard(() async {
        if (original.monthKey == updated.monthKey) {
          final row = await _findRow(sheetId, original.monthKey, original.id);
          await _sheets.spreadsheets.values.update(
            sheets.ValueRange(values: [updated.toRow()]),
            sheetId,
            '${_q(original.monthKey)}!A$row:${Expense.letterLast}$row',
            valueInputOption: 'USER_ENTERED',
          );
        } else {
          // The date moved to another month: move the row to that month's tab.
          await _findRow(sheetId, original.monthKey, original.id);
          await addExpense(sheetId, updated);
          await _deleteRow(sheetId, original);
        }
        return updated;
      });

  @override
  Future<void> deleteExpense(String sheetId, Expense expense) =>
      _guard(() => _deleteRow(sheetId, expense));

  // ---------------------------------------------------------------- money in

  @override
  Future<MoneyIn> addMoneyIn(String sheetId, MoneyIn entry) => _guard(() async {
        await _ensureMoneyInTab(sheetId);
        await _sheets.spreadsheets.values.append(
          sheets.ValueRange(values: [entry.toRow()]),
          sheetId,
          '${_q(AppConfig.moneyInTab)}!A${Expense.headerRow}:J',
          valueInputOption: 'USER_ENTERED',
          insertDataOption: 'OVERWRITE',
        );
        return entry;
      });

  @override
  Future<MoneyIn> updateMoneyIn(String sheetId, MoneyIn entry) => _guard(() async {
        final tab = AppConfig.moneyInTab;
        final row = await _findRow(sheetId, tab, entry.id, letter: MoneyIn.letterId);
        await _sheets.spreadsheets.values.update(
          sheets.ValueRange(values: [entry.toRow()]),
          sheetId,
          '${_q(tab)}!A$row:J$row',
          valueInputOption: 'USER_ENTERED',
        );
        return entry;
      });

  @override
  Future<void> deleteMoneyIn(String sheetId, MoneyIn entry) => _guard(() async {
        final tab = AppConfig.moneyInTab;
        final row = await _findRow(sheetId, tab, entry.id, letter: MoneyIn.letterId);
        final tabId = await _tabId(sheetId, tab);
        await _sheets.spreadsheets.batchUpdate(
          sheets.BatchUpdateSpreadsheetRequest(requests: [
            sheets.Request(
              deleteDimension: sheets.DeleteDimensionRequest(
                range: sheets.DimensionRange(
                  sheetId: tabId,
                  dimension: 'ROWS',
                  startIndex: row - 1,
                  endIndex: row,
                ),
              ),
            ),
          ]),
          sheetId,
        );
      });

  /// Makes sure the Money In tab exists (older spreadsheets lack it).
  Future<void> _ensureMoneyInTab(String id) async {
    if (_tabIds[id] == null) await _refreshTabs(id);
    if (_tabIds[id]!.containsKey(AppConfig.moneyInTab)) return;
    await _refreshTabs(id);
    if (_tabIds[id]!.containsKey(AppConfig.moneyInTab)) return;
    await _writeMoneyInTab(id, await _readMeta(id));
    await _refreshTabs(id);
  }

  Future<void> _deleteRow(String sheetId, Expense expense) async {
    final tab = expense.monthKey;
    final ids = await _idColumn(sheetId, tab);
    final index = ids.indexOf(expense.id);
    if (index < Expense.firstDataRow - 1) throw _staleError();
    final tabId = await _tabId(sheetId, tab);
    final remaining =
        ids.skip(Expense.firstDataRow - 1).where((v) => v.trim().isNotEmpty).length - 1;

    if (remaining <= 0) {
      // Last expense of the month: drop the now-empty monthly tab.
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(deleteSheet: sheets.DeleteSheetRequest(sheetId: tabId)),
        ]),
        sheetId,
      );
      _tabIds[sheetId]?.remove(tab);
      await _writeSummaries(sheetId);
      return;
    }
    await _sheets.spreadsheets.batchUpdate(
      sheets.BatchUpdateSpreadsheetRequest(requests: [
        sheets.Request(
          deleteDimension: sheets.DeleteDimensionRequest(
            range: sheets.DimensionRange(
              sheetId: tabId,
              dimension: 'ROWS',
              startIndex: index,
              endIndex: index + 1,
            ),
          ),
        ),
      ]),
      sheetId,
    );
  }

  // ----------------------------------------------------------------- members

  @override
  Future<List<Member>> listMembers(String sheetId) => _guard(() async {
        try {
          final res = await _drive.permissions.list(
            sheetId,
            $fields: 'permissions(id,type,emailAddress,role,displayName,photoLink)',
          );
          final members = (res.permissions ?? [])
              .where((p) => p.type == 'user' && p.emailAddress != null)
              .map((p) => Member(
                    email: p.emailAddress!,
                    role: SheetRoleX.fromDrive(p.role),
                    name: p.displayName ?? '',
                    permissionId: p.id,
                    photoUrl: p.photoLink,
                  ))
              .toList()
            ..sort((a, b) => a.role.index.compareTo(b.role.index));
          // Keep the in-sheet mirror fresh for collaborators without Drive access.
          unawaited(_writeMembersMirror(sheetId, members).catchError((_) {}));
          return members;
        } on drive.DetailedApiRequestError catch (e) {
          if (e.status == 403 || e.status == 404) {
            return (await _readMeta(sheetId)).members;
          }
          rethrow;
        }
      });

  @override
  Future<void> addMember(String sheetId, String email, SheetRole role, {String? message}) =>
      _guard(() async {
        await _drive.permissions.create(
          drive.Permission()
            ..type = 'user'
            ..role = role.driveRole
            ..emailAddress = email.trim(),
          sheetId,
          sendNotificationEmail: true,
          emailMessage: message,
        );
        await listMembers(sheetId);
      });

  @override
  Future<void> updateMemberRole(String sheetId, Member member, SheetRole role) =>
      _guard(() async {
        await _drive.permissions.update(
          drive.Permission()..role = role.driveRole,
          sheetId,
          member.permissionId!,
        );
        await listMembers(sheetId);
      });

  @override
  Future<void> removeMember(String sheetId, Member member) => _guard(() async {
        await _drive.permissions.delete(sheetId, member.permissionId!);
        await listMembers(sheetId);
      });

  // ------------------------------------------------------------ tab helpers

  void _cacheTabs(String id, sheets.Spreadsheet ss) {
    _tabIds[id] = {
      for (final s in ss.sheets ?? <sheets.Sheet>[])
        if (s.properties?.title != null) s.properties!.title!: s.properties!.sheetId!,
    };
  }

  Future<void> _refreshTabs(String id) async {
    final ss = await _sheets.spreadsheets.get(id, $fields: 'sheets.properties(sheetId,title)');
    _cacheTabs(id, ss);
  }

  Future<int> _tabId(String id, String title) async {
    var tabId = _tabIds[id]?[title];
    if (tabId == null) {
      await _refreshTabs(id);
      tabId = _tabIds[id]?[title];
    }
    if (tabId == null) throw _staleError();
    return tabId;
  }

  /// Month tabs, newest first.
  List<String> _monthTabs(String id) {
    final titles = _tabIds[id]?.keys.where((t) => Expense.parseMonthTitle(t) != null).toList() ??
        <String>[];
    titles.sort((a, b) => Expense.parseMonthTitle(b)!.compareTo(Expense.parseMonthTitle(a)!));
    return titles;
  }

  /// Returns the title of the month's tab, and whether it was just created.
  /// The caller rebuilds the summaries for a new tab ([_writeSummaries]).
  Future<(String, bool)> _ensureMonthTab(String id, DateTime date) async {
    final title = Expense.monthTitle(date);
    if (_tabIds[id] == null) await _refreshTabs(id);
    if (_tabIds[id]!.containsKey(title)) return (title, false);
    await _refreshTabs(id); // someone else may have created it
    if (_tabIds[id]!.containsKey(title)) return (title, false);

    // Keep tabs ordered: Dashboard, All Expenses, newest month ... oldest month.
    final months = _monthTabs(id);
    final newer = months.where((t) => Expense.parseMonthTitle(t)!.isAfter(date)).length;
    final fixedTabs = 1 +
        [AppConfig.allExpensesTab, AppConfig.moneyInTab].where(_tabIds[id]!.containsKey).length;
    final index = fixedTabs + newer;
    final tabId = _newTabId();
    final meta = await _readMeta(id);
    try {
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(
            addSheet: sheets.AddSheetRequest(
              properties: sheets.SheetProperties(
                sheetId: tabId,
                title: title,
                index: index,
                gridProperties: sheets.GridProperties(
                  columnCount: Expense.columnCount,
                  rowCount: 500,
                ),
              ),
            ),
          ),
          ..._monthTabFormat(tabId, meta),
        ]),
        id,
      );
    } on sheets.DetailedApiRequestError catch (e) {
      if (e.status == 400 && (e.message ?? '').contains('already exists')) {
        await _refreshTabs(id);
        return (title, false);
      }
      rethrow;
    }
    _tabIds[id]![title] = tabId;
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: _monthFrame(title, meta)),
      id,
      '${_q(title)}!A1',
      valueInputOption: 'USER_ENTERED',
    );
    return (title, true);
  }

  /// Values of the ID column of a month tab; index i is sheet row i + 1.
  Future<List<String>> _idColumn(String id, String tab, {String? letter}) async {
    try {
      final col = letter ?? Expense.letterId;
      final res = await _sheets.spreadsheets.values.get(id, '${_q(tab)}!$col:$col');
      return (res.values ?? []).map((r) => r.isEmpty ? '' : '${r.first}').toList();
    } on sheets.DetailedApiRequestError catch (e) {
      if (e.status == 400) throw _staleError();
      rethrow;
    }
  }

  /// 1-based row number of the expense in its monthly tab.
  Future<int> _findRow(String id, String tab, String expenseId, {String? letter}) async {
    final ids = await _idColumn(id, tab, letter: letter);
    final index = ids.indexOf(expenseId);
    if (index < Expense.firstDataRow - 1) throw _staleError();
    return index + 1;
  }

  // ------------------------------------------------------------- layout

  /// Bump when the spreadsheet design changes; older sheets are upgraded
  /// automatically the next time an editor opens them.
  static const int layoutVersion = 17;

  static sheets.Color _rgb(int hex) => sheets.Color(
        red: ((hex >> 16) & 0xFF) / 255,
        green: ((hex >> 8) & 0xFF) / 255,
        blue: (hex & 0xFF) / 255,
      );

  // Palette taken from the reference workbook.
  static final _navy = _rgb(0x1F3A5F);
  static final _white = _rgb(0xFFFFFF);
  static final _grey = _rgb(0x666666);
  static final _cardFill = _rgb(0xEAF0F7);
  static final _cardLabel = _rgb(0x5A6B80);
  static final _stripe = _rgb(0xF3F6FA);
  static final _selectorFill = _rgb(0xFFF4CC);

  /// Spending groups shown in month detail (category names -> group).
  static const _debtCategories = ['Loans & EMI'];
  static const _savingCategories = ['Investments'];
  static const _essentialCategories = [
    'Housing', 'Bills and Utilities', 'Groceries', 'Transportation', 'Healthcare', 'Education',
  ];

  static String _moneyPattern(String currency, {bool decimals = true}) {
    final symbol = Currencies.symbol(currency).replaceAll('"', '');
    final d = decimals && currency != 'JPY' ? '.00' : '';
    if (currency == 'INR') {
      // Indian grouping (lakhs and crores): 1,67,545 rather than 167,545.
      return '[>=10000000]"$symbol"##\\,##\\,##\\,##0$d;'
          '[>=100000]"$symbol"##\\,##\\,##0$d;'
          '"$symbol"##,##0$d';
    }
    return '"$symbol"#,##0$d';
  }

  /// Readable text for a failed API call (status and Google's message).
  static String _explain(Object e) {
    if (e is sheets.DetailedApiRequestError) {
      return '${e.status ?? ''} ${e.message ?? ''}'.trim();
    }
    return e.toString();
  }

  static String _col(int index) {
    var n = index + 1;
    var s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  // Small request builders.
  static sheets.GridRange _range(int tab, int r0, int? r1, int c0, int? c1) => sheets.GridRange(
      sheetId: tab, startRowIndex: r0, endRowIndex: r1, startColumnIndex: c0, endColumnIndex: c1);

  static sheets.Request _format(sheets.GridRange r, sheets.CellFormat f, String fields) =>
      sheets.Request(
        repeatCell: sheets.RepeatCellRequest(
          range: r,
          cell: sheets.CellData(userEnteredFormat: f),
          fields: 'userEnteredFormat($fields)',
        ),
      );

  /// Explicit alignment, so headings line up with the values under them.
  static sheets.Request _align(sheets.GridRange r, String horizontal, {bool middle = true}) => _format(
        r,
        sheets.CellFormat(horizontalAlignment: horizontal, verticalAlignment: middle ? 'MIDDLE' : null),
        middle ? 'horizontalAlignment,verticalAlignment' : 'horizontalAlignment',
      );

  /// Removes every dropdown / validation rule from a tab. Needed before
  /// re-applying a layout: rules stay on their column when data moves.
  static sheets.Request _clearValidation(int tab) => sheets.Request(
        setDataValidation: sheets.SetDataValidationRequest(range: sheets.GridRange(sheetId: tab)),
      );

  static sheets.Request _resetFormats(int tab) => sheets.Request(
        repeatCell: sheets.RepeatCellRequest(
          range: sheets.GridRange(sheetId: tab),
          cell: sheets.CellData(),
          fields: 'userEnteredFormat',
        ),
      );

  static sheets.Request _width(int tab, int col, int px, {bool hidden = false}) => sheets.Request(
        updateDimensionProperties: sheets.UpdateDimensionPropertiesRequest(
          range: sheets.DimensionRange(
              sheetId: tab, dimension: 'COLUMNS', startIndex: col, endIndex: col + 1),
          properties: sheets.DimensionProperties(pixelSize: px, hiddenByUser: hidden),
          fields: 'pixelSize,hiddenByUser',
        ),
      );

  static sheets.Request _rowHeight(int tab, int row, int px) => sheets.Request(
        updateDimensionProperties: sheets.UpdateDimensionPropertiesRequest(
          range: sheets.DimensionRange(sheetId: tab, dimension: 'ROWS', startIndex: row, endIndex: row + 1),
          properties: sheets.DimensionProperties(pixelSize: px),
          fields: 'pixelSize',
        ),
      );

  static sheets.Request _sheetProps(int tab, {required int frozenRows}) => sheets.Request(
        updateSheetProperties: sheets.UpdateSheetPropertiesRequest(
          properties: sheets.SheetProperties(
            sheetId: tab,
            gridProperties: sheets.GridProperties(frozenRowCount: frozenRows, hideGridlines: true),
          ),
          fields: 'gridProperties(frozenRowCount,hideGridlines)',
        ),
      );

  static sheets.CellFormat get _titleFormat => sheets.CellFormat(
      textFormat: sheets.TextFormat(bold: true, fontSize: 18, foregroundColor: _navy));
  static sheets.CellFormat get _subtitleFormat =>
      sheets.CellFormat(textFormat: sheets.TextFormat(fontSize: 10, foregroundColor: _grey));
  static sheets.CellFormat get _headerFormat => sheets.CellFormat(
        backgroundColor: _navy,
        textFormat: sheets.TextFormat(bold: true, foregroundColor: _white, fontSize: 10),
        verticalAlignment: 'MIDDLE',
        padding: sheets.Padding(left: 6, right: 6),
      );
  static const _headerFields = 'backgroundColor,textFormat,verticalAlignment,padding';

  static sheets.Request _banding(sheets.GridRange r) => sheets.Request(
        addBanding: sheets.AddBandingRequest(
          bandedRange: sheets.BandedRange(
            range: r,
            rowProperties: sheets.BandingProperties(
              headerColor: _navy,
              firstBandColor: _white,
              secondBandColor: _stripe,
            ),
          ),
        ),
      );

  static sheets.Request _dropdown(sheets.GridRange r, List<String> values, {bool strict = false}) =>
      sheets.Request(
        setDataValidation: sheets.SetDataValidationRequest(
          range: r,
          rule: sheets.DataValidationRule(
            condition: sheets.BooleanCondition(
              type: 'ONE_OF_LIST',
              values: [for (final v in values) sheets.ConditionValue(userEnteredValue: v)],
            ),
            showCustomUi: true,
            strict: strict,
          ),
        ),
      );

  /// Re-applies the design to the whole spreadsheet: converts old month tabs,
  /// formats every month tab, rebuilds All Expenses and the Dashboard.
  /// Returns problems that did not stop the rest from being applied.
  /// Pending design work per spreadsheet. Redesigns delete and recreate
  /// colour bands, filters and charts by ID, so two running at once would
  /// each try to delete what the other already removed.
  final Map<String, Future<void>> _designQueue = {};

  /// Runs [work] after any design work already queued for [id].
  Future<T> _oneAtATime<T>(String id, Future<T> Function() work) {
    final previous = _designQueue[id] ?? Future<void>.value();
    final run = previous.then((_) => work());
    _designQueue[id] = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<List<String>> _applyLayout(String id, SheetMeta meta) =>
      _oneAtATime(id, () => _applyLayoutNow(id, meta));

  Future<List<String>> _applyLayoutNow(String id, SheetMeta meta) async {
    final problems = <String>[];
    final ss = await _sheets.spreadsheets.get(
      id,
      $fields: 'sheets(properties(sheetId,title,index,gridProperties(columnCount)),'
          'bandedRanges(bandedRangeId),basicFilter(range))',
    );
    _cacheTabs(id, ss);

    // Custom categories that are now built in (or became subcategories)
    // are dropped from the spreadsheet's own list.
    final kept = meta.customCategories
        .where((c) =>
            !legacyCategories.containsKey(c.name) &&
            !defaultCategories.any((d) => d.name.toLowerCase() == c.name.toLowerCase()))
        .toList();
    final cleaned = kept.length != meta.customCategories.length;
    if (cleaned) meta = meta.copyWith(customCategories: kept);

    for (final sheet in ss.sheets ?? <sheets.Sheet>[]) {
      final title = sheet.properties!.title!;
      if (Expense.parseMonthTitle(title) == null) continue;
      try {
        await _upgradeMonthTab(id, sheet, meta);
      } catch (e) {
        problems.add('$title: ${_explain(e)}');
      }
    }
    problems.addAll(await _writeSummariesNow(id, meta));
    if (meta.layoutVersion < layoutVersion || cleaned) {
      await _writeMeta(id, meta.copyWith(layoutVersion: layoutVersion));
    }
    return problems;
  }

  /// Converts an older month tab to the current layout (if needed) and
  /// formats it.
  Future<void> _upgradeMonthTab(String id, sheets.Sheet sheet, SheetMeta meta) async {
    final title = sheet.properties!.title!;
    final tabId = sheet.properties!.sheetId!;
    final columns = sheet.properties!.gridProperties?.columnCount ?? 0;
    if (columns < Expense.columnCount) {
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(
            appendDimension: sheets.AppendDimensionRequest(
              sheetId: tabId,
              dimension: 'COLUMNS',
              length: Expense.columnCount - columns,
            ),
          ),
        ]),
        id,
      );
    }
    final res = await _sheets.spreadsheets.values.get(
      id,
      '${_q(title)}!A1:${Expense.letterLast}',
      valueRenderOption: 'UNFORMATTED_VALUE',
      dateTimeRenderOption: 'SERIAL_NUMBER',
    );
    final rows = res.values ?? <List<Object?>>[];

    final requests = <sheets.Request>[
      for (final b in sheet.bandedRanges ?? <sheets.BandedRange>[])
        sheets.Request(deleteBanding: sheets.DeleteBandingRequest(bandedRangeId: b.bandedRangeId)),
      if (sheet.basicFilter != null)
        sheets.Request(clearBasicFilter: sheets.ClearBasicFilterRequest(sheetId: tabId)),
      _resetFormats(tabId),
      _clearValidation(tabId),
      ..._monthTabFormat(tabId, meta),
    ];

    if (Expense.detectLayout(rows) != SheetLayout.v3) {
      // One write that covers every old cell, so nothing is lost midway.
      final expenses = Expense.parseTab(rows, newId: (r) => 'imported-${_newTabId()}-$r');
      final grid = <List<Object>>[
        ..._monthFrame(title, meta),
        for (final e in expenses) e.toRow(),
      ];
      while (grid.length < rows.length) {
        grid.add(List<Object>.filled(Expense.headers.length, ''));
      }
      await _sheets.spreadsheets.values.update(
        sheets.ValueRange(values: grid),
        id,
        '${_q(title)}!A1',
        valueInputOption: 'USER_ENTERED',
      );
    } else {
      await _sheets.spreadsheets.values.update(
        sheets.ValueRange(values: _monthFrame(title, meta)),
        id,
        '${_q(title)}!A1',
        valueInputOption: 'USER_ENTERED',
      );
    }
    await _sheets.spreadsheets.batchUpdate(
      sheets.BatchUpdateSpreadsheetRequest(requests: requests),
      id,
    );
  }

  /// Rows 1–4 of a month tab: title, live subtitle, blank, header.
  /// First column of the month balance (Own money · Borrowed · Spent ·
  /// Remaining) shown at the top right of each month tab, on rows 1–2.
  static const int _balanceCol = Expense.colAmount;

  List<List<Object>> _monthFrame(String title, SheetMeta meta) {
    List<Object> pad(List<Object> r) =>
        [...r, ...List<Object>.filled(Expense.headers.length - r.length, '')];
    final a = Expense.letterAmount;
    final idc = Expense.letterId;
    const first = Expense.firstDataRow;

    // Balance for this month: money in (from the Money In tab) against
    // everything spent on this tab, whatever filter is applied.
    final month = Expense.parseMonthTitle(title);
    final mi = _q(AppConfig.moneyInTab);
    final miDate = '$mi!\$${MoneyIn.letterDate}\$$first:\$${MoneyIn.letterDate}';
    final miAmount = '$mi!\$${MoneyIn.letterAmount}\$$first:\$${MoneyIn.letterAmount}';
    final miType = '$mi!\$${MoneyIn.letterType}\$$first:\$${MoneyIn.letterType}';
    String cell(int offset) => '${_col(_balanceCol + offset)}2';
    String moneyIn(String typeTest) => month == null
        ? '0'
        : '=IFERROR(SUMIFS($miAmount,$miDate,">="&DATE(${month.year},${month.month},1),'
            '$miDate,"<"&DATE(${month.year},${month.month + 1},1),$miType,"$typeTest"),0)';
    List<Object> before(Object firstCell) =>
        [firstCell, for (var i = 1; i < _balanceCol; i++) ''];

    return [
      pad([
        ...before('$title – Expenses'),
        'OWN MONEY',
        'BORROWED',
        'SPENT',
        '=IF(${cell(3)}<0,"OVERSPENT","REMAINING")',
      ]),
      pad([
        ...before('=SUBTOTAL(102,$a$first:$a)&" of "&COUNTA($idc$first:$idc)&" expenses shown   ·   '
            'Filter with the ▼ buttons; the total below follows your filter."'),
        moneyIn('<>${MoneyIn.borrowed}'),
        moneyIn(MoneyIn.borrowed),
        '=SUM($a$first:$a)',
        // Cash left: own money plus borrowed, minus what was spent.
        '=${cell(0)}+${cell(1)}-${cell(2)}',
      ]),
      // Total row. SUBTOTAL(109) counts only the rows a filter leaves visible,
      // so filtering by category or subcategory shows that group's total.
      pad([
        for (var i = 0; i < Expense.colAmount - 1; i++) '',
        'Filtered total',
        '=SUBTOTAL(109,$a$first:$a)',
      ]),
      Expense.headers,
    ];
  }

  /// Styling for the total row (row 3): label in the column before
  /// [amountCol], the figure in [amountCol].
  List<sheets.Request> _totalRowFormat(int tabId, int amountCol, String currency) => [
        _format(
          _range(tabId, 2, 3, amountCol - 1, amountCol + 1),
          sheets.CellFormat(
            backgroundColor: _cardFill,
            textFormat: sheets.TextFormat(bold: true, fontSize: 11, foregroundColor: _navy),
            numberFormat: sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(currency)),
          ),
          'backgroundColor,textFormat,numberFormat',
        ),
        _align(_range(tabId, 2, 3, amountCol - 1, amountCol + 1), 'RIGHT'),
        _rowHeight(tabId, 2, 30),
      ];

  /// Formatting for a month tab (v2 layout).
  List<sheets.Request> _monthTabFormat(int tabId, SheetMeta meta) {
    const h = Expense.headerRow - 1; // 0-based header row
    final catalog = CategoryCatalog(meta.customCategories, meta.customSubcategories);
    final categories = catalog.all.map((c) => c.name).toList();
    return [
      _sheetProps(tabId, frozenRows: Expense.headerRow),
      _format(_range(tabId, 0, 1, 0, 1), _titleFormat, 'textFormat'),
      _format(_range(tabId, 1, 2, 0, 1), _subtitleFormat, 'textFormat'),
      _format(_range(tabId, h, h + 1, 0, Expense.columnCount), _headerFormat, _headerFields),
      _rowHeight(tabId, 0, 36),
      _rowHeight(tabId, h, 32),
      _format(
        _range(tabId, h + 1, null, 0, Expense.columnCount),
        sheets.CellFormat(
          verticalAlignment: 'MIDDLE',
          wrapStrategy: 'CLIP',
          textFormat: sheets.TextFormat(fontSize: 10),
        ),
        'verticalAlignment,wrapStrategy,textFormat',
      ),
      _format(
        _range(tabId, h + 1, null, Expense.colDate, Expense.colDate + 1),
        sheets.CellFormat(numberFormat: sheets.NumberFormat(type: 'DATE', pattern: 'dd mmm yyyy')),
        'numberFormat',
      ),
      _format(
        _range(tabId, h + 1, null, Expense.colAmount, Expense.colAmount + 1),
        sheets.CellFormat(
          numberFormat: sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(meta.currency)),
          textFormat: sheets.TextFormat(bold: true, fontSize: 10),
        ),
        'numberFormat,textFormat',
      ),
      for (final (c, px) in [
        (0, 110), (1, 170), (2, 170), (3, 240), (4, 140), (5, 150), (6, 150), (7, 240),
      ])
        _width(tabId, c, px),
      for (var c = Expense.colId; c < Expense.headers.length; c++) _width(tabId, c, 120, hidden: true),
      _align(_range(tabId, h, null, 0, Expense.columnCount), 'LEFT'),
      _align(_range(tabId, h, null, Expense.colAmount, Expense.colAmount + 1), 'RIGHT'),
      ..._totalRowFormat(tabId, Expense.colAmount, meta.currency),
      // Month balance at the top right (rows 1–2).
      _format(
        _range(tabId, 0, 1, _balanceCol, _balanceCol + 4),
        sheets.CellFormat(
          backgroundColor: _cardFill,
          textFormat: sheets.TextFormat(bold: true, fontSize: 9, foregroundColor: _cardLabel),
          verticalAlignment: 'BOTTOM',
        ),
        'backgroundColor,textFormat,verticalAlignment',
      ),
      _format(
        _range(tabId, 1, 2, _balanceCol, _balanceCol + 4),
        sheets.CellFormat(
          backgroundColor: _cardFill,
          textFormat: sheets.TextFormat(bold: true, fontSize: 12, foregroundColor: _navy),
          numberFormat: sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(meta.currency)),
        ),
        'backgroundColor,textFormat,numberFormat',
      ),
      _align(_range(tabId, 0, 2, _balanceCol, _balanceCol + 4), 'RIGHT', middle: false),
      _rowHeight(tabId, 1, 28),
      _banding(_range(tabId, h, null, 0, Expense.columnCount)),
      sheets.Request(
        setBasicFilter: sheets.SetBasicFilterRequest(
          filter: sheets.BasicFilter(range: _range(tabId, h, null, 0, Expense.columnCount)),
        ),
      ),
      _dropdown(_range(tabId, h + 1, null, Expense.colCategory, Expense.colCategory + 1), categories),
      _dropdown(_range(tabId, h + 1, null, Expense.colSubcategory, Expense.colSubcategory + 1),
          catalog.allSubcategories),
      _dropdown(_range(tabId, h + 1, null, Expense.colPayment, Expense.colPayment + 1),
          PaymentMethods.all),
    ];
  }

  /// Rebuilds the All Expenses and Dashboard tabs.
  Future<List<String>> _writeSummaries(String id, [SheetMeta? meta]) =>
      _oneAtATime(id, () => _writeSummariesNow(id, meta));

  Future<List<String>> _writeSummariesNow(String id, [SheetMeta? meta]) async {
    meta ??= await _readMeta(id);
    final problems = <String>[];
    await _refreshTabs(id);
    final months = _monthTabs(id); // newest first
    try {
      problems.addAll(await _writeAllExpenses(id, months, meta));
    } catch (e) {
      problems.add('All Expenses: ${_explain(e)}');
    }
    try {
      await _writeMoneyInTab(id, meta);
    } catch (e) {
      problems.add('Money In: ${_explain(e)}');
    }
    try {
      problems.addAll(await _writeDashboard(id, months, meta));
    } catch (e) {
      problems.add('Dashboard: ${_explain(e)}');
    }
    await _refreshTabs(id);
    return problems;
  }

  /// Creates (if needed) and formats the Money In tab. Existing entries are
  /// left untouched; only rows 1–4 and the formatting are written.
  Future<void> _writeMoneyInTab(String id, SheetMeta meta) async {
    const title = AppConfig.moneyInTab;
    var tab = await _tabDetails(id, title);
    if (tab == null) {
      final hasAll = (await _tabDetails(id, AppConfig.allExpensesTab)) != null;
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(
            addSheet: sheets.AddSheetRequest(
              properties: sheets.SheetProperties(
                sheetId: _newTabId(),
                title: title,
                index: hasAll ? 2 : 1,
                gridProperties:
                    sheets.GridProperties(rowCount: 500, columnCount: MoneyIn.headers.length),
              ),
            ),
          ),
        ]),
        id,
      );
      tab = await _tabDetails(id, title);
    }
    final tabId = tab!.properties!.sheetId!;
    final symbol = Currencies.symbol(meta.currency).replaceAll('"', '');
    const first = Expense.firstDataRow;
    final amt = MoneyIn.letterAmount;
    List<Object> pad(List<Object> r) =>
        [...r, ...List<Object>.filled(MoneyIn.headers.length - r.length, '')];
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: [
        pad(['Money In']),
        pad([
          '="Total "&TEXT(SUM($amt$first:$amt),"$symbol#,##0")&"   ·   Opening balances, income '
              'and borrowed money. The Dashboard compares this with spending for each month."',
        ]),
        pad([
          for (var i = 0; i < MoneyIn.colAmount - 1; i++) '',
          'Filtered total',
          '=SUBTOTAL(109,$amt$first:$amt)',
        ]),
        MoneyIn.headers,
      ]),
      id,
      '${_q(title)}!A1',
      valueInputOption: 'USER_ENTERED',
    );
    const h = Expense.headerRow - 1;
    final cols = MoneyIn.headers.length;
    await _sheets.spreadsheets.batchUpdate(
      sheets.BatchUpdateSpreadsheetRequest(requests: [
        for (final b in tab.bandedRanges ?? <sheets.BandedRange>[])
          sheets.Request(deleteBanding: sheets.DeleteBandingRequest(bandedRangeId: b.bandedRangeId)),
        if (tab.basicFilter != null)
          sheets.Request(clearBasicFilter: sheets.ClearBasicFilterRequest(sheetId: tabId)),
        _resetFormats(tabId),
        _clearValidation(tabId),
        _sheetProps(tabId, frozenRows: Expense.headerRow),
        _format(_range(tabId, 0, 1, 0, 1), _titleFormat, 'textFormat'),
        _format(_range(tabId, 1, 2, 0, 1), _subtitleFormat, 'textFormat'),
        _format(_range(tabId, h, h + 1, 0, cols), _headerFormat, _headerFields),
        _rowHeight(tabId, 0, 36),
        _rowHeight(tabId, h, 32),
        _format(
          _range(tabId, h + 1, null, 0, cols),
          sheets.CellFormat(wrapStrategy: 'CLIP', textFormat: sheets.TextFormat(fontSize: 10)),
          'wrapStrategy,textFormat',
        ),
        _format(_range(tabId, h + 1, null, MoneyIn.colDate, MoneyIn.colDate + 1),
            sheets.CellFormat(numberFormat: sheets.NumberFormat(type: 'DATE', pattern: 'dd mmm yyyy')),
            'numberFormat'),
        _format(
          _range(tabId, h + 1, null, MoneyIn.colAmount, MoneyIn.colAmount + 1),
          sheets.CellFormat(
            numberFormat: sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(meta.currency)),
            textFormat: sheets.TextFormat(bold: true, fontSize: 10),
          ),
          'numberFormat,textFormat',
        ),
        for (final (c, px) in [(0, 110), (1, 170), (2, 260), (3, 170), (4, 130), (5, 240)])
          _width(tabId, c, px),
        for (var c = MoneyIn.colId; c < cols; c++) _width(tabId, c, 120, hidden: true),
        _align(_range(tabId, h, null, 0, cols), 'LEFT'),
        _align(_range(tabId, h, null, MoneyIn.colAmount, MoneyIn.colAmount + 1), 'RIGHT'),
        ..._totalRowFormat(tabId, MoneyIn.colAmount, meta.currency),
        _banding(_range(tabId, h, null, 0, cols)),
        sheets.Request(
          setBasicFilter: sheets.SetBasicFilterRequest(
            filter: sheets.BasicFilter(range: _range(tabId, h, null, 0, cols)),
          ),
        ),
        _dropdown(_range(tabId, h + 1, null, MoneyIn.colType, MoneyIn.colType + 1), MoneyIn.types),
      ]),
      id,
    );
  }

  Future<sheets.Sheet?> _tabDetails(String id, String title) async {
    final ss = await _sheets.spreadsheets.get(
      id,
      $fields: 'sheets(properties(sheetId,title,index,gridProperties(columnCount)),'
          'charts(chartId),slicers(slicerId),'
          'bandedRanges(bandedRangeId),basicFilter(range))',
    );
    return (ss.sheets ?? <sheets.Sheet>[]).where((s) => s.properties?.title == title).firstOrNull;
  }

  /// One combined, filterable list of every expense (formula-driven).
  Future<List<String>> _writeAllExpenses(String id, List<String> months, SheetMeta meta) async {
    const title = AppConfig.allExpensesTab;
    var tab = await _tabDetails(id, title);
    if (tab == null) {
      final tabId = _newTabId();
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(
            addSheet: sheets.AddSheetRequest(
              properties: sheets.SheetProperties(
                sheetId: tabId,
                title: title,
                index: 1,
                gridProperties: sheets.GridProperties(rowCount: 1000, columnCount: 20),
              ),
            ),
          ),
        ]),
        id,
      );
      tab = await _tabDetails(id, title);
    }
    final tabId = tab!.properties!.sheetId!;
    const first = Expense.firstDataRow;
    final stack = months.map((m) => '${_q(m)}!A$first:${Expense.letterNotes}').join(';');
    final values = <List<Object>>[
      ['All Expenses'],
      [
        '=SUBTOTAL(102,E$first:E)&" expenses shown   ·   Every month in one list. Filter with the ▼ '
            'buttons on the header row; the total below follows your filter. To change an expense, '
            'edit it in the app or in its month tab."',
      ],
      ['', '', '', 'Filtered total', '=SUBTOTAL(109,E$first:E)'],
      [
        'Date', 'Category', 'Subcategory', 'Description', 'Amount', 'Payment Method', 'Paid By',
        'Notes', 'Month', 'Year',
      ],
      if (months.isNotEmpty)
        [
          '=IFERROR(QUERY({$stack},"select * where Col5 is not null order by Col1 desc",0),"")',
          '', '', '', '', '', '', '',
          '=ARRAYFORMULA(IF(A$first:A="","",TEXT(A$first:A,"mmmm yyyy")))',
          '=ARRAYFORMULA(IF(A$first:A="","",YEAR(A$first:A)))',
        ],
    ];
    await _sheets.spreadsheets.values.clear(sheets.ClearValuesRequest(), id, '${_q(title)}!A1:Z');
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: values),
      id,
      '${_q(title)}!A1',
      valueInputOption: 'USER_ENTERED',
    );

    const h = Expense.headerRow - 1;
    final data = _range(tabId, h, null, 0, 10);
    await _sheets.spreadsheets.batchUpdate(
      sheets.BatchUpdateSpreadsheetRequest(requests: [
        for (final s in tab.slicers ?? <sheets.Slicer>[])
          sheets.Request(deleteEmbeddedObject: sheets.DeleteEmbeddedObjectRequest(objectId: s.slicerId)),
        for (final b in tab.bandedRanges ?? <sheets.BandedRange>[])
          sheets.Request(deleteBanding: sheets.DeleteBandingRequest(bandedRangeId: b.bandedRangeId)),
        if (tab.basicFilter != null)
          sheets.Request(clearBasicFilter: sheets.ClearBasicFilterRequest(sheetId: tabId)),
        _resetFormats(tabId),
        _clearValidation(tabId),
        _sheetProps(tabId, frozenRows: Expense.headerRow),
        _format(_range(tabId, 0, 1, 0, 1), _titleFormat, 'textFormat'),
        _format(_range(tabId, 1, 2, 0, 1), _subtitleFormat, 'textFormat'),
        _format(_range(tabId, h, h + 1, 0, 10), _headerFormat, _headerFields),
        _rowHeight(tabId, 0, 36),
        _rowHeight(tabId, h, 32),
        _format(_range(tabId, h + 1, null, 0, 1),
            sheets.CellFormat(numberFormat: sheets.NumberFormat(type: 'DATE', pattern: 'dd mmm yyyy')),
            'numberFormat'),
        _format(
          _range(tabId, h + 1, null, 4, 5),
          sheets.CellFormat(
            numberFormat: sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(meta.currency)),
            textFormat: sheets.TextFormat(bold: true),
          ),
          'numberFormat,textFormat',
        ),
        _format(_range(tabId, h + 1, null, 9, 10),
            sheets.CellFormat(numberFormat: sheets.NumberFormat(type: 'NUMBER', pattern: '0')),
            'numberFormat'),
        for (final (c, px) in [
          (0, 110), (1, 170), (2, 170), (3, 240), (4, 120), (5, 150), (6, 150), (7, 220), (8, 140),
          (9, 70), (10, 24),
        ])
          _width(tabId, c, px),
        _align(_range(tabId, h, null, 0, 10), 'LEFT'),
        _align(_range(tabId, h, null, 4, 5), 'RIGHT'),
        ..._totalRowFormat(tabId, 4, meta.currency),
        _banding(_range(tabId, h, null, 0, 10)),
        // Filter buttons on the header row, like the month tabs. (Slicers
        // from earlier versions are removed above.)
        sheets.Request(setBasicFilter: sheets.SetBasicFilterRequest(filter: sheets.BasicFilter(range: data))),
      ]),
      id,
    );
    return const [];
  }

  /// Overview dashboard modelled on the reference workbook: summary cards,
  /// a category × month table, charts, and a month detail with a selector.
  Future<List<String>> _writeDashboard(String id, List<String> newestFirst, SheetMeta meta) async {
    final problems = <String>[];
    final dash = await _tabDetails(id, AppConfig.dashboardTab);
    if (dash == null) return ['Dashboard tab is missing'];
    final tab = dash.properties!.sheetId!;
    final months = newestFirst.reversed.toList(); // oldest → newest, like the reference
    final categories = CategoryCatalog(meta.customCategories, meta.customSubcategories)
        .all
        .map((c) => c.name)
        .toList();
    const methods = PaymentMethods.all;
    final n = months.length;
    final a = Expense.letterAmount, c = Expense.letterCategory, p = Expense.letterPayment;
    const f = Expense.firstDataRow;

    // ---- Geometry (1-based rows, 0-based columns).
    const headerRow = 7;
    const firstCat = headerRow + 1;
    final lastCat = firstCat + categories.length - 1;
    final totalRow = lastCat + 1;
    final totalCol = 1 + n; // after the month columns
    final shareCol = totalCol + 1;
    final lastCol = max(shareCol, 23);
    final lm = n == 0 ? 'B' : _col(n); // last month column letter
    final tc = _col(totalCol);

    final moneyRow = totalRow + 1; // "Own money" per month
    final borrowedRow = totalRow + 2; // "Borrowed" per month
    final remainRow = totalRow + 3; // "Remaining" per month
    final chartRow1 = totalRow + 5; // 1-based row where charts start
    final chartRow2 = chartRow1 + 18;
    final detailRow = chartRow2 + 17;
    final selectorRow = detailRow + 1;
    final detailHeader = detailRow + 3;
    final detailFirst = detailHeader + 1;
    final detailCatLast = detailFirst + categories.length - 1;
    final detailCatTotal = detailCatLast + 1;
    final detailPayLast = detailFirst + methods.length - 1;
    final detailPayTotal = detailPayLast + 1;
    final groupLast = detailFirst + 3;
    final groupTotal = groupLast + 1;
    final detailEnd = [detailCatTotal, detailPayTotal, groupTotal].reduce(max);
    final detailChartRow = detailEnd + 2;

    final rows = detailEnd;
    // A hidden helper column holds chart labels that include the share,
    // e.g. "Groceries (2.6%)", so hovering a bar shows the percentage too.
    final labelCol = lastCol + 1;
    final groupLabelCol = lastCol + 2; // "Essential Living: Groceries, Housing"
    final grid = List.generate(rows, (_) => List<Object>.filled(lastCol + 3, ''));
    void put(int row, int col, Object v) => grid[row - 1][col] = v;

    // ---- Title and cards.
    put(1, 0, 'Expense Overview');
    put(2, 0, n == 0
        ? 'No expenses yet. Totals, cards and charts fill in automatically from the month tabs.'
        : 'Auto-calculated from the ${n == 1 ? 'month tab' : '$n month tabs'} '
            '(${months.first} – ${months.last}). Amounts in ${meta.currency}.');
    put(4, 0, 'TOTAL SPEND');
    put(4, 1, 'AVG / ACTIVE MONTH');
    put(4, 3, 'HIGHEST MONTH');
    put(4, 5, 'TOP CATEGORY');
    final catTotals = '$tc$firstCat:$tc$lastCat';
    final monthTotals = 'B$totalRow:$lm$totalRow';
    put(5, 0, '=$tc$totalRow');
    put(5, 1, n == 0 ? 0 : '=$tc$totalRow/MAX(1,COUNTIF($monthTotals,">0"))');
    put(5, 3, n == 0 ? '-' : '=IF($tc$totalRow=0,"-",INDEX(B$headerRow:$lm$headerRow,'
        'MATCH(MAX($monthTotals),$monthTotals,0)))');
    put(5, 5, '=IF($tc$totalRow=0,"-",INDEX(A$firstCat:A$lastCat,MATCH(MAX($catTotals),$catTotals,0)))');

    // ---- Category × month table.
    put(headerRow, 0, 'Category');
    for (var i = 0; i < n; i++) {
      put(headerRow, 1 + i, "'${months[i]}"); // apostrophe: keep as text, not a date
    }
    put(headerRow, totalCol, 'Total');
    put(headerRow, shareCol, '% Share');
    for (var r = 0; r < categories.length; r++) {
      final row = firstCat + r;
      put(row, 0, categories[r]);
      for (var i = 0; i < n; i++) {
        final t = _q(months[i]);
        put(row, 1 + i, '=SUMIFS($t!\$$a\$$f:\$$a,$t!\$$c\$$f:\$$c,\$A$row)');
      }
      put(row, totalCol, n == 0 ? 0 : '=SUM(B$row:$lm$row)');
      put(row, shareCol, '=IF(\$$tc\$$totalRow=0,0,$tc$row/\$$tc\$$totalRow)');
    }
    put(totalRow, 0, 'Total');
    for (var col = 1; col <= totalCol; col++) {
      final l = _col(col);
      put(totalRow, col, '=SUM($l$firstCat:$l$lastCat)');
    }
    put(totalRow, shareCol, '=SUM(${_col(shareCol)}$firstCat:${_col(shareCol)}$lastCat)');

    // ---- Money in and what is left, per month.
    final mi = _q(AppConfig.moneyInTab);
    final miDate = '$mi!\$${MoneyIn.letterDate}\$$f:\$${MoneyIn.letterDate}';
    final miAmount = '$mi!\$${MoneyIn.letterAmount}\$$f:\$${MoneyIn.letterAmount}';
    final miType = '$mi!\$${MoneyIn.letterType}\$$f:\$${MoneyIn.letterType}';
    final miAccount = '$mi!\$${MoneyIn.letterAccount}\$$f:\$${MoneyIn.letterAccount}';
    put(moneyRow, 0, 'Own money');
    put(borrowedRow, 0, 'Borrowed');
    put(remainRow, 0, 'Remaining');
    for (var i = 0; i < n; i++) {
      final d = Expense.parseMonthTitle(months[i])!;
      final inMonth = '$miDate,">="&DATE(${d.year},${d.month},1),'
          '$miDate,"<"&DATE(${d.year},${d.month + 1},1)';
      put(moneyRow, 1 + i,
          '=IFERROR(SUMIFS($miAmount,$inMonth,$miType,"<>${MoneyIn.borrowed}"),0)');
      put(borrowedRow, 1 + i,
          '=IFERROR(SUMIFS($miAmount,$inMonth,$miType,"${MoneyIn.borrowed}"),0)');
    }
    put(moneyRow, totalCol, n == 0 ? 0 : '=SUM(B$moneyRow:$lm$moneyRow)');
    put(borrowedRow, totalCol, n == 0 ? 0 : '=SUM(B$borrowedRow:$lm$borrowedRow)');
    for (var col = 1; col <= totalCol; col++) {
      final l = _col(col);
      // Cash left: own money plus borrowed, minus what was spent.
      put(remainRow, col, '=$l$moneyRow+$l$borrowedRow-$l$totalRow');
    }

    // ---- Month detail with a month selector.
    put(detailRow, 0, 'MONTH DETAIL');
    put(selectorRow, 0, 'Select month ▸');
    put(selectorRow, 1, n == 0 ? '' : "'${newestFirst.first}");
    put(selectorRow, 3, 'Pick any month in the yellow cell; the tables and charts below update.');
    final sel = '\$B\$$selectorRow';
    String ind(String col) => 'INDIRECT("\'"&$sel&"\'!$col$f:$col")';
    String monthSum(String col, String criteria) =>
        'IFERROR(SUMIFS(${ind(a)},${ind(col)},$criteria),0)';

    for (final (col, text) in [
      (0, 'Category'), (1, 'Amount'), (2, '% of Month'),
      (4, 'Payment method'), (5, 'Amount'), (6, '% of Month'),
      (8, 'Spending group'), (9, 'Amount'), (10, '% of Month'),
      (12, 'Paid by'), (13, 'Amount'),
      (15, 'Balance'), (16, 'Amount'),
      (18, 'Account'), (19, 'Amount'),
      (21, 'Subcategory'), (22, 'Amount'), (23, '% of selection'),
    ]) {
      put(detailHeader, col, text);
    }
    for (var r = 0; r < categories.length; r++) {
      final row = detailFirst + r;
      put(row, 0, categories[r]);
      put(row, 1, '=${monthSum(c, '\$A$row')}');
      put(row, 2, '=IF(\$B\$$detailCatTotal=0,0,B$row/\$B\$$detailCatTotal)');
      put(row, labelCol, '=A$row&" ("&TEXT(C$row,"0.0%")&")"');
    }
    put(detailCatTotal, 0, 'Total');
    put(detailCatTotal, 1, '=SUM(B$detailFirst:B$detailCatLast)');
    put(detailCatTotal, 2, '=SUM(C$detailFirst:C$detailCatLast)');
    for (var r = 0; r < methods.length; r++) {
      final row = detailFirst + r;
      put(row, 4, methods[r]);
      put(row, 5, '=${monthSum(p, '\$E$row')}');
      put(row, 6, '=IF(\$F\$$detailPayTotal=0,0,F$row/\$F\$$detailPayTotal)');
    }
    put(detailPayTotal, 4, 'Total');
    put(detailPayTotal, 5, '=SUM(F$detailFirst:F$detailPayLast)');
    put(detailPayTotal, 6, '=SUM(G$detailFirst:G$detailPayLast)');
    String sumOf(List<String> cats) => cats.map((x) => monthSum(c, '"$x"')).join('+');
    final groups = [
      ('Debt & Loans', '=${sumOf(_debtCategories)}'),
      ('Savings & Investments', '=${sumOf(_savingCategories)}'),
      ('Essential Living', '=${sumOf(_essentialCategories)}'),
      ('Lifestyle & Other', '=\$B\$$detailCatTotal-SUM(J$detailFirst:J${detailFirst + 2})'),
    ];
    // Chart labels for the groups: the group name plus the categories in it
    // that have spending this month, so hovering a slice shows what it holds.
    final catNames = '\$A\$$detailFirst:\$A\$$detailCatLast';
    final catAmounts = '\$B\$$detailFirst:\$B\$$detailCatLast';
    String names(List<String> l) => '{${l.map((x) => '"$x"').join(',')}}';
    final grouped = [..._debtCategories, ..._savingCategories, ..._essentialCategories];
    final memberTests = [
      'ISNUMBER(MATCH($catNames,${names(_debtCategories)},0))',
      'ISNUMBER(MATCH($catNames,${names(_savingCategories)},0))',
      'ISNUMBER(MATCH($catNames,${names(_essentialCategories)},0))',
      'ISNA(MATCH($catNames,${names(grouped)},0))', // everything else
    ];
    for (var r = 0; r < groups.length; r++) {
      final row = detailFirst + r;
      put(row, groupLabelCol,
          '=I$row&IFERROR(": "&TEXTJOIN(", ",TRUE,FILTER($catNames,$catAmounts>0,${memberTests[r]})),"")');
    }
    for (var r = 0; r < groups.length; r++) {
      final row = detailFirst + r;
      put(row, 8, groups[r].$1);
      put(row, 9, groups[r].$2);
      put(row, 10, '=IF(\$J\$$groupTotal=0,0,J$row/\$J\$$groupTotal)');
    }
    // Balance for the selected month: money in by type, spent, remaining.
    const monthNames = '{"January","February","March","April","May","June","July","August",'
        '"September","October","November","December"}';
    final start = 'DATE(VALUE(RIGHT($sel,4)),MATCH(LEFT($sel,LEN($sel)-5),$monthNames,0),1)';
    final end = 'EOMONTH($start,0)';
    for (var r = 0; r < MoneyIn.types.length; r++) {
      final row = detailFirst + r;
      put(row, 15, MoneyIn.types[r]);
      put(row, 16,
          '=IFERROR(SUMIFS($miAmount,$miType,"${MoneyIn.types[r]}",$miDate,">="&$start,$miDate,"<="&$end),0)');
    }
    final availableRow = detailFirst + MoneyIn.types.length;
    put(availableRow, 15, 'Total available');
    put(availableRow, 16, '=SUM(Q$detailFirst:Q${availableRow - 1})');
    put(availableRow + 1, 15, 'Spent');
    put(availableRow + 1, 16, '=\$B\$$detailCatTotal');
    put(availableRow + 2, 15, 'Remaining');
    put(availableRow + 2, 16, '=Q$availableRow-Q${availableRow + 1}');
    put(detailFirst, 18,
        '=IFERROR(QUERY(FILTER({$miAccount,$miAmount},$miDate>=$start,$miDate<=$end,$miAccount<>""),'
        '"select Col1, sum(Col2) group by Col1 order by sum(Col2) desc label sum(Col2) \'\'",0),"")');
    // Subcategory breakdown for the selected month and the category picked
    // in the second selector ("All categories" lists every pair).
    const allCategories = 'All categories';
    put(selectorRow, 21, 'Select category ▸');
    put(selectorRow, 22, allCategories);
    final catSel = '\$W\$$selectorRow';
    final subcat = ind(Expense.letterSubcategory);
    const subEnd = 60; // rows reserved for the list
    put(detailFirst, 21,
        '=IFERROR(IF($catSel="$allCategories",'
        'QUERY({ARRAYFORMULA(${ind(c)}&" › "&$subcat),${ind(a)}},"select Col1, sum(Col2) '
        'where Col2 is not null group by Col1 order by sum(Col2) desc label sum(Col2) \'\'",0),'
        'QUERY({${ind(c)},$subcat,${ind(a)}},"select Col2, sum(Col3) where Col3 is not null '
        'and Col1 = \'"&$catSel&"\' group by Col2 order by sum(Col3) desc label sum(Col3) \'\'",0)),"")');
    put(detailFirst, 23,
        '=ARRAYFORMULA(IF(W$detailFirst:W${detailFirst + subEnd - 1}="","",'
        'W$detailFirst:W${detailFirst + subEnd - 1}/SUM(W$detailFirst:W${detailFirst + subEnd - 1})))');
    put(groupTotal, 8, 'Total');
    put(groupTotal, 9, '=SUM(J$detailFirst:J$groupLast)');
    put(groupTotal, 10, '=SUM(K$detailFirst:K$groupLast)');
    put(detailFirst, 12,
        '=IFERROR(QUERY({${ind(Expense.letterPaidBy)},${ind(a)}},"select Col1, sum(Col2) '
        'where Col1 is not null and Col1 <> \'\' group by Col1 order by sum(Col2) desc '
        'label sum(Col2) \'\'",0),"")');

    // ---- Make room: one column per tracked month, plus the detail tables.
    final columns = dash.properties!.gridProperties?.columnCount ?? 26;
    if (columns < lastCol + 3) {
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(
            appendDimension: sheets.AppendDimensionRequest(
              sheetId: tab,
              dimension: 'COLUMNS',
              length: lastCol + 3 - columns,
            ),
          ),
        ]),
        id,
      );
    }

    // ---- Write values.
    await _sheets.spreadsheets.values.clear(
      sheets.ClearValuesRequest(),
      id,
      "'${AppConfig.dashboardTab}'!A1:AZ1000",
    );
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: grid),
      id,
      "'${AppConfig.dashboardTab}'!A1",
      valueInputOption: 'USER_ENTERED',
    );

    // ---- Formatting.
    final money0 = sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(meta.currency, decimals: false));
    final money = sheets.NumberFormat(type: 'CURRENCY', pattern: _moneyPattern(meta.currency));
    final pct = sheets.NumberFormat(type: 'PERCENT', pattern: '0.0%');
    sheets.Request merge(int r, int c0, int c1) => sheets.Request(
        mergeCells: sheets.MergeCellsRequest(range: _range(tab, r, r + 1, c0, c1), mergeType: 'MERGE_ALL'));
    final cardFields = 'backgroundColor,textFormat,verticalAlignment,numberFormat';
    final totalFormat = sheets.CellFormat(backgroundColor: _cardFill, textFormat: sheets.TextFormat(bold: true));
    final h = headerRow - 1, dh = detailHeader - 1;

    final requests = <sheets.Request>[
      for (final ch in dash.charts ?? <sheets.EmbeddedChart>[])
        sheets.Request(deleteEmbeddedObject: sheets.DeleteEmbeddedObjectRequest(objectId: ch.chartId)),
      for (final b in dash.bandedRanges ?? <sheets.BandedRange>[])
        sheets.Request(deleteBanding: sheets.DeleteBandingRequest(bandedRangeId: b.bandedRangeId)),
      sheets.Request(unmergeCells: sheets.UnmergeCellsRequest(range: sheets.GridRange(sheetId: tab))),
      _clearValidation(tab),
      _resetFormats(tab),
      _sheetProps(tab, frozenRows: 0),
      _format(_range(tab, 0, 1, 0, 1),
          sheets.CellFormat(textFormat: sheets.TextFormat(bold: true, fontSize: 20, foregroundColor: _navy)),
          'textFormat'),
      _format(_range(tab, 1, 2, 0, 1), _subtitleFormat, 'textFormat'),
      _rowHeight(tab, 0, 40),
      // Cards: A, B:C, D:E, F:G on rows 4–5.
      _format(
        _range(tab, 3, 4, 0, 7),
        sheets.CellFormat(
          backgroundColor: _cardFill,
          textFormat: sheets.TextFormat(bold: true, fontSize: 9, foregroundColor: _cardLabel),
          verticalAlignment: 'BOTTOM',
        ),
        'backgroundColor,textFormat,verticalAlignment',
      ),
      _format(
        _range(tab, 4, 5, 0, 7),
        sheets.CellFormat(
          backgroundColor: _cardFill,
          textFormat: sheets.TextFormat(bold: true, fontSize: 18, foregroundColor: _navy),
          verticalAlignment: 'TOP',
          numberFormat: money0,
        ),
        cardFields,
      ),
      _rowHeight(tab, 3, 26),
      _rowHeight(tab, 4, 40),
      for (final (c0, c1) in [(1, 3), (3, 5), (5, 7)]) ...[merge(3, c0, c1), merge(4, c0, c1)],
      // Category × month table.
      _format(_range(tab, h, h + 1, 0, shareCol + 1), _headerFormat, _headerFields),
      _format(_range(tab, h, h + 1, 0, shareCol + 1),
          sheets.CellFormat(numberFormat: sheets.NumberFormat(type: 'TEXT', pattern: '@')), 'numberFormat'),
      _rowHeight(tab, h, 32),
      _banding(_range(tab, h, totalRow - 1, 0, shareCol + 1)),
      _format(_range(tab, h + 1, totalRow, 1, totalCol + 1), sheets.CellFormat(numberFormat: money0), 'numberFormat'),
      _format(_range(tab, h + 1, totalRow, shareCol, shareCol + 1), sheets.CellFormat(numberFormat: pct),
          'numberFormat'),
      _format(_range(tab, totalRow - 1, totalRow, 0, shareCol + 1), totalFormat, 'backgroundColor,textFormat'),
      _format(_range(tab, h + 1, totalRow, totalCol, totalCol + 1),
          sheets.CellFormat(textFormat: sheets.TextFormat(bold: true)), 'textFormat'),
      // Money in / Remaining rows under the table.
      _format(_range(tab, totalRow, remainRow, 1, totalCol + 1), sheets.CellFormat(numberFormat: money0),
          'numberFormat'),
      _format(_range(tab, remainRow - 1, remainRow, 0, totalCol + 1), totalFormat, 'backgroundColor,textFormat'),
      _align(_range(tab, totalRow, remainRow, 0, 1), 'LEFT'),
      _align(_range(tab, totalRow, remainRow, 1, totalCol + 1), 'RIGHT'),
      // Balance block in the month detail.
      _format(_range(tab, dh + 1, detailEnd + 20, 19, 20), sheets.CellFormat(numberFormat: money), 'numberFormat'),
      _format(_range(tab, dh + 1, detailEnd + 60, 22, 23), sheets.CellFormat(numberFormat: money), 'numberFormat'),
      _format(_range(tab, dh + 1, detailEnd + 60, 23, 24), sheets.CellFormat(numberFormat: pct), 'numberFormat'),
      // Category selector for the subcategory table.
      _format(_range(tab, selectorRow - 1, selectorRow, 21, 22),
          sheets.CellFormat(textFormat: sheets.TextFormat(bold: true)), 'textFormat'),
      _format(
        _range(tab, selectorRow - 1, selectorRow, 22, 23),
        sheets.CellFormat(
          backgroundColor: _selectorFill,
          textFormat: sheets.TextFormat(bold: true, fontSize: 11, foregroundColor: _navy),
          numberFormat: sheets.NumberFormat(type: 'TEXT', pattern: '@'),
          borders: sheets.Borders(
            top: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
            bottom: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
            left: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
            right: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
          ),
        ),
        'backgroundColor,textFormat,numberFormat,borders',
      ),
      _dropdown(_range(tab, selectorRow - 1, selectorRow, 22, 23), [allCategories, ...categories], strict: true),
      _align(_range(tab, selectorRow - 1, selectorRow, 21, 22), 'RIGHT'),
      _align(_range(tab, selectorRow - 1, selectorRow, 22, 23), 'CENTER'),
      for (final row in [availableRow, availableRow + 2])
        _format(_range(tab, row - 1, row, 15, 17), totalFormat, 'backgroundColor,textFormat'),
      // Month detail.
      _format(_range(tab, detailRow - 1, detailRow, 0, 1),
          sheets.CellFormat(textFormat: sheets.TextFormat(bold: true, fontSize: 12, foregroundColor: _navy)),
          'textFormat'),
      _format(_range(tab, selectorRow - 1, selectorRow, 0, 1),
          sheets.CellFormat(textFormat: sheets.TextFormat(bold: true)), 'textFormat'),
      _format(
        _range(tab, selectorRow - 1, selectorRow, 1, 2),
        sheets.CellFormat(
          backgroundColor: _selectorFill,
          textFormat: sheets.TextFormat(bold: true, fontSize: 11, foregroundColor: _navy),
          // Plain text, so a picked month is not converted to a date.
          numberFormat: sheets.NumberFormat(type: 'TEXT', pattern: '@'),
          borders: sheets.Borders(
            top: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
            bottom: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
            left: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
            right: sheets.Border(style: 'SOLID_MEDIUM', color: _navy),
          ),
        ),
        'backgroundColor,textFormat,numberFormat,borders',
      ),
      _format(_range(tab, selectorRow - 1, selectorRow, 3, 4), _subtitleFormat, 'textFormat'),
      if (n > 0) _dropdown(_range(tab, selectorRow - 1, selectorRow, 1, 2), newestFirst, strict: true),
      for (final (c0, c1) in [(0, 3), (4, 7), (8, 11), (12, 14), (15, 17), (18, 20), (21, 24)])
        _format(_range(tab, dh, dh + 1, c0, c1), _headerFormat, _headerFields),
      _rowHeight(tab, dh, 30),
      for (final col in [1, 5, 9, 13, 16])
        _format(_range(tab, dh + 1, detailEnd, col, col + 1), sheets.CellFormat(numberFormat: money),
            'numberFormat'),
      for (final col in [2, 6, 10])
        _format(_range(tab, dh + 1, detailEnd, col, col + 1), sheets.CellFormat(numberFormat: pct),
            'numberFormat'),
      for (final (row, c0, c1) in [(detailCatTotal, 0, 3), (detailPayTotal, 4, 7), (groupTotal, 8, 11)])
        _format(_range(tab, row - 1, row, c0, c1), totalFormat, 'backgroundColor,textFormat'),
      // Alignment: names left, figures right, headings matching their column.
      _align(_range(tab, 3, 5, 0, 7), 'LEFT', middle: false), // cards
      _align(_range(tab, h, totalRow, 0, 1), 'LEFT'),
      _align(_range(tab, h, totalRow, 1, shareCol + 1), 'RIGHT'),
      _align(_range(tab, selectorRow - 1, selectorRow, 0, 1), 'LEFT'),
      _align(_range(tab, selectorRow - 1, selectorRow, 1, 2), 'CENTER'),
      for (final col in [0, 4, 8, 12, 15, 18]) _align(_range(tab, dh, detailEnd + 20, col, col + 1), 'LEFT'),
      _align(_range(tab, dh, detailEnd + 60, 21, 22), 'LEFT'),
      for (final col in [22, 23]) _align(_range(tab, dh, detailEnd + 60, col, col + 1), 'RIGHT'),
      for (final col in [1, 2, 5, 6, 9, 10, 13, 16, 19])
        _align(_range(tab, dh, detailEnd + 20, col, col + 1), 'RIGHT'),
      _format(_range(tab, detailEnd, detailEnd + 20, 13, 14), sheets.CellFormat(numberFormat: money),
          'numberFormat'),
      // Column widths.
      _width(tab, 0, 200),
      _width(tab, labelCol, 160, hidden: true),
      _width(tab, groupLabelCol, 160, hidden: true),
      for (var col = 1; col <= lastCol; col++)
        _width(tab, col, col == 21 ? 230 : (col == 22 ? 190 : (col == totalCol ? 130 : 120))),
    ];
    await _sheets.spreadsheets.batchUpdate(
      sheets.BatchUpdateSpreadsheetRequest(requests: requests),
      id,
    );

    // ---- Charts, one at a time so one failure doesn't block the others.
    if (n == 0) return problems;
    sheets.ChartData src(int r0, int r1, int c0, int c1) => sheets.ChartData(
        sourceRange: sheets.ChartSourceRange(sources: [_range(tab, r0, r1, c0, c1)]));
    sheets.EmbeddedObjectPosition at(int row1Based, int offsetX, int w, int hgt) =>
        sheets.EmbeddedObjectPosition(
          overlayPosition: sheets.OverlayPosition(
            anchorCell: sheets.GridCoordinate(sheetId: tab, rowIndex: row1Based - 1, columnIndex: 0),
            offsetXPixels: offsetX,
            widthPixels: w,
            heightPixels: hgt,
          ),
        );
    final navySeries = sheets.ColorStyle(rgbColor: _navy);
    final charts = <(String, sheets.EmbeddedChart)>[
      (
        'Spending by Category',
        sheets.EmbeddedChart(
          position: at(chartRow1, 0, 560, 340),
          spec: sheets.ChartSpec(
            title: 'Spending by Category',
            pieChart: sheets.PieChartSpec(
              legendPosition: 'RIGHT_LEGEND',
              pieHole: 0.5,
              domain: src(firstCat - 1, lastCat, 0, 1),
              series: src(firstCat - 1, lastCat, totalCol, totalCol + 1),
            ),
          ),
        ),
      ),
      (
        'Monthly Spending by Category',
        sheets.EmbeddedChart(
          position: at(chartRow1, 580, 620, 340),
          spec: sheets.ChartSpec(
            title: 'Monthly Spending by Category',
            basicChart: sheets.BasicChartSpec(
              chartType: 'COLUMN',
              stackedType: 'STACKED',
              legendPosition: 'RIGHT_LEGEND',
              headerCount: 1,
              domains: [sheets.BasicChartDomain(domain: src(h, totalRow - 1, 0, 1))],
              series: [
                for (var i = 0; i < n; i++)
                  sheets.BasicChartSeries(series: src(h, totalRow - 1, 1 + i, 2 + i), targetAxis: 'LEFT_AXIS'),
              ],
            ),
          ),
        ),
      ),
      (
        'Total Monthly Spending Trend',
        sheets.EmbeddedChart(
          position: at(chartRow2, 0, 1200, 300),
          spec: sheets.ChartSpec(
            title: 'Total Monthly Spending Trend',
            basicChart: sheets.BasicChartSpec(
              chartType: n == 1 ? 'COLUMN' : 'LINE',
              legendPosition: 'NO_LEGEND',
              headerCount: 0,
              domains: [sheets.BasicChartDomain(domain: src(h, h + 1, 1, totalCol))],
              series: [
                sheets.BasicChartSeries(
                  series: src(totalRow - 1, totalRow, 1, totalCol),
                  targetAxis: 'LEFT_AXIS',
                  colorStyle: navySeries,
                ),
              ],
            ),
          ),
        ),
      ),
      (
        'Selected month by category',
        sheets.EmbeddedChart(
          position: at(detailChartRow, 0, 560, 380),
          spec: sheets.ChartSpec(
            title: 'Selected month – spend by category',
            // The labels live in a hidden column; charts skip those by default.
            hiddenDimensionStrategy: 'SHOW_ALL',
            basicChart: sheets.BasicChartSpec(
              chartType: 'BAR',
              legendPosition: 'NO_LEGEND',
              headerCount: 0,
              domains: [
                sheets.BasicChartDomain(
                    domain: src(detailFirst - 1, detailCatLast, labelCol, labelCol + 1)),
              ],
              series: [
                sheets.BasicChartSeries(
                  series: src(detailFirst - 1, detailCatLast, 1, 2),
                  targetAxis: 'BOTTOM_AXIS',
                  colorStyle: navySeries,
                ),
              ],
            ),
          ),
        ),
      ),
      (
        'Selected month by spending group',
        sheets.EmbeddedChart(
          position: at(detailChartRow, 580, 620, 420),
          spec: sheets.ChartSpec(
            title: 'Selected month – spending groups',
            // The labels live in a hidden column; charts skip those by default.
            hiddenDimensionStrategy: 'SHOW_ALL',
            pieChart: sheets.PieChartSpec(
              // Labels list each group's categories, so they need the width.
              legendPosition: 'BOTTOM_LEGEND',
              pieHole: 0.5,
              domain: src(detailFirst - 1, groupLast, groupLabelCol, groupLabelCol + 1),
              series: src(detailFirst - 1, groupLast, 9, 10),
            ),
          ),
        ),
      ),
    ];
    for (final (name, chart) in charts) {
      try {
        await _sheets.spreadsheets.batchUpdate(
          sheets.BatchUpdateSpreadsheetRequest(requests: [
            sheets.Request(addChart: sheets.AddChartRequest(chart: chart)),
          ]),
          id,
        );
      } catch (e) {
        problems.add('Chart "$name": ${_explain(e)}');
      }
    }
    return problems;
  }


  // ------------------------------------------------------------- meta tab

  Future<SheetMeta> _readMeta(String id) async {
    final res = await _sheets.spreadsheets.values.get(
      id,
      "'${AppConfig.metaTab}'!A1:M500",
      valueRenderOption: 'UNFORMATTED_VALUE',
    );
    return _parseMeta(res.values ?? []);
  }

  SheetMeta _parseMeta(List<List<Object?>> rows) {
    String cell(List<Object?> r, int i) => i < r.length && r[i] != null ? '${r[i]}'.trim() : '';
    final settings = <String, String>{};
    final members = <Member>[];
    final categories = <CategoryDef>[];
    final subcategories = <String, List<String>>{};
    for (final r in rows.skip(1)) {
      if (cell(r, 11).isNotEmpty && cell(r, 12).isNotEmpty) {
        subcategories.putIfAbsent(cell(r, 11), () => []).add(cell(r, 12));
      }
      if (cell(r, 0).isNotEmpty) settings[cell(r, 0)] = cell(r, 1);
      if (cell(r, 3).isNotEmpty) {
        members.add(Member(
          email: cell(r, 3),
          role: SheetRoleX.parse(cell(r, 4)),
          name: cell(r, 5),
        ));
      }
      if (cell(r, 7).isNotEmpty) {
        categories.add(CategoryDef(
          name: cell(r, 7),
          iconKey: cell(r, 8).isEmpty ? 'tag' : cell(r, 8),
          color: CategoryDef.parseHex(cell(r, 9)),
          isCustom: true,
        ));
      }
    }
    return SheetMeta(
      currency: settings['currency']?.isNotEmpty == true ? settings['currency']! : 'INR',
      ownerEmail: settings['ownerEmail'] ?? '',
      layoutVersion: int.tryParse(settings['layoutVersion'] ?? '') ?? 0,
      members: members,
      customCategories: categories,
      customSubcategories: subcategories,
    );
  }

  Future<void> _writeMeta(String id, SheetMeta meta, {bool writeHeaders = false}) async {
    final m = AppConfig.metaTab;
    final settings = [
      ['schemaVersion', '1'],
      ['currency', meta.currency],
      ['ownerEmail', meta.ownerEmail],
      ['layoutVersion', '${meta.layoutVersion}'],
    ];
    await _sheets.spreadsheets.values.batchClear(
      sheets.BatchClearValuesRequest(ranges: ["'$m'!A2:B500", "'$m'!H2:J500", "'$m'!L2:M500"]),
      id,
    );
    await _sheets.spreadsheets.values.batchUpdate(
      sheets.BatchUpdateValuesRequest(
        valueInputOption: 'RAW',
        data: [
          if (writeHeaders)
            sheets.ValueRange(range: "'$m'!A1:J1", values: [
              ['Setting', 'Value', '', 'Member Email', 'Role', 'Name', '', 'Category', 'Icon', 'Color'],
            ]),
          sheets.ValueRange(range: "'$m'!A2", values: settings),
          sheets.ValueRange(range: "'$m'!L1", values: [
            ['Subcategory Of', 'Subcategory'],
            for (final e in meta.customSubcategories.entries)
              for (final sub in e.value) [e.key, sub],
          ]),
          if (meta.customCategories.isNotEmpty)
            sheets.ValueRange(
              range: "'$m'!H2",
              values: [
                for (final c in meta.customCategories) [c.name, c.iconKey, c.colorHex],
              ],
            ),
        ],
      ),
      id,
    );
    if (writeHeaders || meta.members.isNotEmpty) {
      await _writeMembersMirror(id, meta.members);
    }
  }

  Future<void> _writeMembersMirror(String id, List<Member> members) async {
    final m = AppConfig.metaTab;
    await _sheets.spreadsheets.values.clear(sheets.ClearValuesRequest(), id, "'$m'!D2:F500");
    if (members.isEmpty) return;
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: [
        for (final mem in members) [mem.email, mem.role.name, mem.name],
      ]),
      id,
      "'$m'!D2",
      valueInputOption: 'RAW',
    );
  }

  // ------------------------------------------------------- per-user registry

  Future<_Registry> _registry() async {
    final cached = _registryCache;
    if (cached != null) return cached;
    final res = await _drive.files.list(
      spaces: 'appDataFolder',
      q: "name = '$_registryName'",
      $fields: 'files(id)',
    );
    final files = res.files ?? [];
    if (files.isEmpty) {
      return _registryCache = _Registry();
    }
    final fileId = files.first.id!;
    final media = await _drive.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;
    final text = await utf8.decodeStream(media.stream);
    return _registryCache = _Registry.fromJson(text, fileId);
  }

  Future<void> _saveRegistry() async {
    final reg = await _registry();
    final bytes = utf8.encode(reg.toJson());
    final media = drive.Media(Stream.value(bytes), bytes.length, contentType: 'application/json');
    if (reg.fileId == null) {
      final f = await _drive.files.create(
        drive.File()
          ..name = _registryName
          ..parents = ['appDataFolder'],
        uploadMedia: media,
        $fields: 'id',
      );
      reg.fileId = f.id;
    } else {
      await _drive.files.update(drive.File(), reg.fileId!, uploadMedia: media);
    }
  }

  // ------------------------------------------------------------------ misc

  int _newTabId() => 100000 + _random.nextInt(1 << 30);

  static String _q(String tab) => "'${tab.replaceAll("'", "''")}'";

  static bool _sameEmail(String a, String b) => a.trim().toLowerCase() == b.trim().toLowerCase();

  BackendException _staleError() => BackendException(
      'This expense was changed or deleted by someone else. Pull to refresh and try again.');

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on BackendException {
      rethrow;
    } on sheets.DetailedApiRequestError catch (e) {
      throw _mapApiError(e.status, e.message);
    } on SocketException {
      throw BackendException('No internet connection. Check your network and try again.');
    } on http.ClientException {
      throw BackendException('Network error. Check your connection and try again.');
    } on TimeoutException {
      throw BackendException('Google took too long to respond. Please try again.');
    } on StateError catch (e) {
      throw BackendException(e.message, isAuth: true);
    }
  }

  BackendException _mapApiError(int? status, String? message) {
    switch (status) {
      case 401:
        return BackendException('Your Google session expired. Please sign in again.',
            isAuth: true);
      case 403:
        return BackendException(
            "You don't have permission to do that on this spreadsheet.",
            isPermission: true);
      case 404:
        return BackendException(
            'Spreadsheet not found. It may have been deleted or access was removed.');
      case 429:
        return BackendException('Too many requests to Google. Wait a moment and retry.');
      default:
        return BackendException(message ?? 'Google API error ($status).');
    }
  }
}

class _Registry {
  _Registry({Map<String, String>? joined, Map<String, String>? hidden, this.fileId})
      : joined = joined ?? {},
        hidden = hidden ?? {};

  /// id -> name of sheets shared with the user and added by link.
  final Map<String, String> joined;

  /// id -> name of sheets the user removed from the app.
  final Map<String, String> hidden;
  String? fileId;

  factory _Registry.fromJson(String text, String fileId) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      Map<String, String> map(Object? v) =>
          v is Map ? v.map((k, v) => MapEntry('$k', '$v')) : <String, String>{};
      return _Registry(joined: map(j['joined']), hidden: map(j['hidden']), fileId: fileId);
    } catch (_) {
      return _Registry(fileId: fileId);
    }
  }

  String toJson() => jsonEncode({'version': 1, 'joined': joined, 'hidden': hidden});
}

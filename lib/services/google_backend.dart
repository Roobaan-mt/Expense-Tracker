import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;

import '../core/config.dart';
import '../models/category.dart';
import '../models/expense.dart';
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
            _boldRow(firstTabId, 0, 1, fontSize: 16),
            _boldRow(firstTabId, 3, 4),
          ]),
          id,
        );
        _tabIds[id] = {AppConfig.dashboardTab: firstTabId, AppConfig.metaTab: metaTabId};

        await _writeMeta(
          id,
          SheetMeta(
            currency: currency,
            ownerEmail: user.email,
            members: [Member(email: user.email, role: SheetRole.owner, name: user.name)],
          ),
          writeHeaders: true,
        );
        await _writeDashboard(id, const []);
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
  Future<SheetData> loadSheet(String sheetId) => _guard(() async {
        final ss = await _sheets.spreadsheets.get(
          sheetId,
          $fields: 'properties.title,sheets.properties(sheetId,title,index)',
        );
        _cacheTabs(sheetId, ss);
        final monthTabs = _monthTabs(sheetId);
        final ranges = [
          "'${AppConfig.metaTab}'!A1:J500",
          for (final t in monthTabs) "${_q(t)}!A2:K",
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
        for (var t = 0; t < monthTabs.length && t + 1 < valueRanges.length; t++) {
          final rows = valueRanges[t + 1].values ?? <List<Object?>>[];
          for (var r = 0; r < rows.length; r++) {
            final row = rows[r];
            final missingId = row.isEmpty || '${row.first ?? ''}'.trim().isEmpty;
            final e = Expense.fromRow(row, fallbackId: 'imported-${_newTabId()}-$r');
            if (e == null) continue;
            expenses.add(e);
            if (missingId) {
              idFixes.add(sheets.ValueRange(
                range: '${_q(monthTabs[t])}!A${r + 2}',
                values: [
                  [e.id],
                ],
              ));
            }
          }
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
        );
      });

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
  Future<void> saveMeta(String sheetId, SheetMeta meta) =>
      _guard(() => _writeMeta(sheetId, meta));

  @override
  Future<Expense> addExpense(String sheetId, Expense expense) => _guard(() async {
        final tab = await _ensureMonthTab(sheetId, expense.date);
        await _sheets.spreadsheets.values.append(
          sheets.ValueRange(values: [expense.toRow()]),
          sheetId,
          '${_q(tab)}!A:K',
          valueInputOption: 'USER_ENTERED',
          insertDataOption: 'INSERT_ROWS',
        );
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
            '${_q(original.monthKey)}!A$row:K$row',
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

  Future<void> _deleteRow(String sheetId, Expense expense) async {
    final tab = expense.monthKey;
    final ids = await _columnA(sheetId, tab);
    final index = ids.indexOf(expense.id);
    if (index < 1) throw _staleError();
    final tabId = await _tabId(sheetId, tab);
    final remaining = ids.skip(1).where((v) => v.trim().isNotEmpty).length - 1;

    if (remaining <= 0) {
      // Last expense of the month: drop the now-empty monthly tab.
      await _sheets.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(deleteSheet: sheets.DeleteSheetRequest(sheetId: tabId)),
        ]),
        sheetId,
      );
      _tabIds[sheetId]?.remove(tab);
      await _writeDashboard(sheetId, _monthTabs(sheetId));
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

  /// Returns the title of the month's tab, creating it on first use.
  Future<String> _ensureMonthTab(String id, DateTime date) async {
    final title = Expense.monthTitle(date);
    if (_tabIds[id] == null) await _refreshTabs(id);
    if (_tabIds[id]!.containsKey(title)) return title;
    await _refreshTabs(id); // someone else may have created it
    if (_tabIds[id]!.containsKey(title)) return title;

    // Keep tabs ordered: Dashboard, newest month ... oldest month.
    final months = _monthTabs(id);
    final newer = months.where((t) => Expense.parseMonthTitle(t)!.isAfter(date)).length;
    final index = 1 + newer;
    final tabId = _newTabId();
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
                  frozenRowCount: 1,
                  columnCount: Expense.columnCount,
                  rowCount: 200,
                ),
              ),
            ),
          ),
          _boldRow(tabId, 0, 1, background: true),
          _numberFormat(tabId, 1, 'DATE', 'dd mmm yyyy'),
          _numberFormat(tabId, 2, 'NUMBER', '#,##0.00'),
          sheets.Request(
            updateDimensionProperties: sheets.UpdateDimensionPropertiesRequest(
              range: sheets.DimensionRange(
                sheetId: tabId,
                dimension: 'COLUMNS',
                startIndex: 0,
                endIndex: 1,
              ),
              properties: sheets.DimensionProperties(hiddenByUser: true),
              fields: 'hiddenByUser',
            ),
          ),
        ]),
        id,
      );
    } on sheets.DetailedApiRequestError catch (e) {
      if (e.status == 400 && (e.message ?? '').contains('already exists')) {
        await _refreshTabs(id);
        return title;
      }
      rethrow;
    }
    _tabIds[id]![title] = tabId;
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: [Expense.headers]),
      id,
      '${_q(title)}!A1:K1',
      valueInputOption: 'RAW',
    );
    await _writeDashboard(id, _monthTabs(id));
    return title;
  }

  Future<List<String>> _columnA(String id, String tab) async {
    try {
      final res = await _sheets.spreadsheets.values.get(id, '${_q(tab)}!A:A');
      return (res.values ?? []).map((r) => r.isEmpty ? '' : '${r.first}').toList();
    } on sheets.DetailedApiRequestError catch (e) {
      if (e.status == 400) throw _staleError();
      rethrow;
    }
  }

  /// 1-based row number of the expense in its monthly tab.
  Future<int> _findRow(String id, String tab, String expenseId) async {
    final ids = await _columnA(id, tab);
    final index = ids.indexOf(expenseId);
    if (index < 1) throw _staleError();
    return index + 1;
  }

  /// Rewrites the Dashboard tab so totals stay correct as months are added.
  Future<void> _writeDashboard(String id, List<String> months, [SheetMeta? meta]) async {
    meta ??= await _readMeta(id);
    final rows = <List<Object>>[
      ['Expense Dashboard'],
      ['Generated by Expense Tracker. Totals update automatically as expenses change.'],
      [],
      ['Month', 'Total', 'Transactions', '', 'Category', 'Total'],
    ];
    final categories = CategoryCatalog(meta.customCategories).all.map((c) => c.name).toList();
    final count = max(months.length + 1, categories.length);
    for (var i = 0; i < count; i++) {
      final row = <Object>[];
      if (i < months.length) {
        final t = _q(months[i]);
        row.addAll([months[i], '=SUM($t!C2:C)', '=COUNTA($t!A2:A)']);
      } else if (i == months.length) {
        final end = 4 + months.length;
        row.addAll([
          'All time',
          months.isEmpty ? 0 : '=SUM(B5:B$end)',
          months.isEmpty ? 0 : '=SUM(C5:C$end)',
        ]);
      } else {
        row.addAll(['', '', '']);
      }
      row.add('');
      if (i < categories.length) {
        final name = categories[i].replaceAll('"', '""');
        final f = months.isEmpty
            ? '0'
            : months.map((m) => 'SUMIF(${_q(m)}!D2:D,"$name",${_q(m)}!C2:C)').join('+');
        row.addAll([categories[i], '=$f']);
      }
      rows.add(row);
    }
    await _sheets.spreadsheets.values.clear(
      sheets.ClearValuesRequest(),
      id,
      "'${AppConfig.dashboardTab}'!A1:Z1000",
    );
    await _sheets.spreadsheets.values.update(
      sheets.ValueRange(values: rows),
      id,
      "'${AppConfig.dashboardTab}'!A1",
      valueInputOption: 'USER_ENTERED',
    );
  }

  sheets.Request _boldRow(int tabId, int start, int end,
      {double fontSize = 10, bool background = false}) {
    return sheets.Request(
      repeatCell: sheets.RepeatCellRequest(
        range: sheets.GridRange(sheetId: tabId, startRowIndex: start, endRowIndex: end),
        cell: sheets.CellData(
          userEnteredFormat: sheets.CellFormat(
            textFormat: sheets.TextFormat(bold: true, fontSize: fontSize.toInt()),
            backgroundColor: background
                ? sheets.Color(red: 0.91, green: 0.94, blue: 0.99)
                : null,
          ),
        ),
        fields: background
            ? 'userEnteredFormat(textFormat,backgroundColor)'
            : 'userEnteredFormat.textFormat',
      ),
    );
  }

  sheets.Request _numberFormat(int tabId, int column, String type, String pattern) {
    return sheets.Request(
      repeatCell: sheets.RepeatCellRequest(
        range: sheets.GridRange(
          sheetId: tabId,
          startRowIndex: 1,
          startColumnIndex: column,
          endColumnIndex: column + 1,
        ),
        cell: sheets.CellData(
          userEnteredFormat: sheets.CellFormat(
            numberFormat: sheets.NumberFormat(type: type, pattern: pattern),
          ),
        ),
        fields: 'userEnteredFormat.numberFormat',
      ),
    );
  }

  // ------------------------------------------------------------- meta tab

  Future<SheetMeta> _readMeta(String id) async {
    final res = await _sheets.spreadsheets.values.get(
      id,
      "'${AppConfig.metaTab}'!A1:J500",
      valueRenderOption: 'UNFORMATTED_VALUE',
    );
    return _parseMeta(res.values ?? []);
  }

  SheetMeta _parseMeta(List<List<Object?>> rows) {
    String cell(List<Object?> r, int i) => i < r.length && r[i] != null ? '${r[i]}'.trim() : '';
    final settings = <String, String>{};
    final members = <Member>[];
    final categories = <CategoryDef>[];
    for (final r in rows.skip(1)) {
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
      members: members,
      customCategories: categories,
    );
  }

  Future<void> _writeMeta(String id, SheetMeta meta, {bool writeHeaders = false}) async {
    final m = AppConfig.metaTab;
    final settings = [
      ['schemaVersion', '1'],
      ['currency', meta.currency],
      ['ownerEmail', meta.ownerEmail],
    ];
    await _sheets.spreadsheets.values.batchClear(
      sheets.BatchClearValuesRequest(ranges: ["'$m'!A2:B500", "'$m'!H2:J500"]),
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

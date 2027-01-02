import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'addons_screen.dart';
import 'flox_qr_import.dart';
import 'flox_typography.dart';
import 'iptv_ingestion.dart';
import 'playback_provider_service.dart';
import 'profile_storage.dart';
import 'services/parental_control_service.dart';
import 'services/stremio_addons_catalog_service.dart';
import 'settings_screen.dart';
import 'settings_theme_store.dart';
import 'tv_focus.dart';
import 'widgets/flox_filter_box_dialog.dart';
import 'widgets/flox_search_bar.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/tv_click_to_edit_field.dart';

enum _AddonSourceTab {
  installed,
  communityAvailable,
}

enum _AddonTypeTab {
  all,
  streams,
  catalog,
  metadata,
}

enum _AddonCardColumn {
  info,
  action,
  remove,
}

class _AddonCardFocusNodes {
  final FocusNode info;
  final FocusNode action;
  final FocusNode remove;

  _AddonCardFocusNodes(String key)
      : info = FocusNode(debugLabel: 'addon_info_$key'),
        action = FocusNode(debugLabel: 'addon_action_$key'),
        remove = FocusNode(debugLabel: 'addon_remove_$key');

  void dispose() {
    info.dispose();
    action.dispose();
    remove.dispose();
  }
}

class FloxAddonsManagerPane extends StatefulWidget {
  final VoidCallback? onBack;
  final VoidCallback? onHome;
  final bool showHeaderNav;
  final bool autofocusInitialControl;
  final VoidCallback? onMoveUpToTopTabs;

  const FloxAddonsManagerPane({
    super.key,
    this.onBack,
    this.onHome,
    this.showHeaderNav = true,
    this.autofocusInitialControl = true,
    this.onMoveUpToTopTabs,
  });

  @override
  State<FloxAddonsManagerPane> createState() => _FloxAddonsManagerPaneState();
}

class _FloxAddonsManagerPaneState extends State<FloxAddonsManagerPane> {
  static const Color _cardSurface = Color(0xCC0D131F);
  static const Color _pillBg = Color(0x990B101B);
  static const Color _purple = Color(0xFF8B5CF6);
  static const Color _coral = Color(0xFFF43F5E);
  static const Color _mint = Color(0xFF34D399);

  FloxAddonManageCategory _manageCategory = FloxAddonManageCategory.stremioAddons;
  _AddonSourceTab _sourceTab = _AddonSourceTab.communityAvailable;
  _AddonTypeTab _typeTab = _AddonTypeTab.all;

  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  bool _isFetchingCommunity = false;
  bool _isLoadingMoreCommunity = false;
  bool _isBatchInstalling = false;
  int _batchCompleted = 0;
  int _batchTotal = 0;
  bool _isUpdatingAll = false;
  int _updateCompleted = 0;
  int _updateTotal = 0;
  final Set<String> _installingIds = <String>{};
  final Set<FloxAddonManageCategory> _hydratedCategories =
      <FloxAddonManageCategory>{};

  // Live stremio-addons.net/api/v0/* state
  List<StremioCatalogCategory> _apiCategories =
      StremioAddonsCatalogService.defaultQuickCategories;
  String _selectedApiCategory = 'all';
  List<FloxExtensionItem> _liveStremioItems = <FloxExtensionItem>[];
  String? _nextCursor;
  bool _hasMoreCommunity = false;
  bool _usingFallbackCatalog = false;

  final FocusNode _backFocusNode = FocusNode(debugLabel: 'addons_back_pill');
  final FocusNode _homeFocusNode = FocusNode(debugLabel: 'addons_home_pill');
  final FocusNode _manageFocusNode = FocusNode(debugLabel: 'addons_manage_pill');
  final FocusNode _sourceFocusNode = FocusNode(debugLabel: 'addons_source_pill');
  final FocusNode _typeFocusNode = FocusNode(debugLabel: 'addons_type_pill');
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'addons_search_field');
  final FocusNode _installAllFocusNode =
      FocusNode(debugLabel: 'addons_install_all_btn');
  final FocusNode _updateAllFocusNode =
      FocusNode(debugLabel: 'addons_update_all_btn');
  final FocusNode _addAddonFocusNode =
      FocusNode(debugLabel: 'addons_add_custom_btn');
  final FocusNode _overflowFocusNode =
      FocusNode(debugLabel: 'addons_overflow_btn');
  final FocusNode _metadataFocusNode =
      FocusNode(debugLabel: 'addons_metadata_card');
  final FocusNode _loadMoreFocusNode =
      FocusNode(debugLabel: 'addons_load_more_btn');
  final List<FocusNode> _categoryChipNodes = <FocusNode>[];
  final Map<String, _AddonCardFocusNodes> _cardFocusNodes =
      <String, _AddonCardFocusNodes>{};
  final ScrollController _listScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    AddonsRegistry.revision.addListener(_onRegistryChanged);
    FloxExtendedSettingsStore.revision.addListener(_onRegistryChanged);
    ParentalControlService.instance.isAdultUnlockedNotifier
        .addListener(_onParentalChanged);
    unawaited(_loadApiCategories());
    unawaited(_ensureCommunityCatalogLoaded());
    if (widget.autofocusInitialControl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final initialNode = widget.showHeaderNav &&
                (widget.onBack != null || widget.onHome != null)
            ? (widget.onBack != null ? _backFocusNode : _homeFocusNode)
            : _manageFocusNode;
        safeRequestFocus(initialNode, isMounted: () => mounted);
      });
    }
  }

  @override
  void dispose() {
    _backFocusNode.dispose();
    _homeFocusNode.dispose();
    _manageFocusNode.dispose();
    _sourceFocusNode.dispose();
    _typeFocusNode.dispose();
    _searchFocusNode.dispose();
    _searchCtrl.dispose();
    _installAllFocusNode.dispose();
    _updateAllFocusNode.dispose();
    _addAddonFocusNode.dispose();
    _overflowFocusNode.dispose();
    _metadataFocusNode.dispose();
    _loadMoreFocusNode.dispose();
    for (final node in _categoryChipNodes) {
      node.dispose();
    }
    _categoryChipNodes.clear();
    for (final group in _cardFocusNodes.values) {
      group.dispose();
    }
    _cardFocusNodes.clear();
    _listScrollController.dispose();
    AddonsRegistry.revision.removeListener(_onRegistryChanged);
    FloxExtendedSettingsStore.revision.removeListener(_onRegistryChanged);
    ParentalControlService.instance.isAdultUnlockedNotifier
        .removeListener(_onParentalChanged);
    super.dispose();
  }

  String _cardFocusKey(FloxExtensionItem item) =>
      '${item.id}|${_canonicalUrl(item.url)}';

  _AddonCardFocusNodes _nodesForCard(FloxExtensionItem item) {
    final key = _cardFocusKey(item);
    return _cardFocusNodes.putIfAbsent(key, () => _AddonCardFocusNodes(key));
  }

  FocusNode _categoryChipNodeAt(int idx) {
    while (_categoryChipNodes.length <= idx) {
      _categoryChipNodes.add(
        FocusNode(debugLabel: 'addons_cat_chip_${_categoryChipNodes.length}'),
      );
    }
    return _categoryChipNodes[idx];
  }

  bool _isNodeAttached(FocusNode? node) {
    if (node == null || !node.canRequestFocus) return false;
    final ctx = node.context;
    return ctx != null && ctx.mounted;
  }

  bool _moveFocusTo(FocusNode? node, {double alignment = 0.2}) {
    if (!_isNodeAttached(node)) return false;
    try {
      node!.requestFocus();
      safeEnsureVisible(node.context, alignment: alignment);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _isDirectionalKeyEvent(KeyEvent event) =>
      event is KeyDownEvent || event is KeyRepeatEvent;

  bool _focusFirstCategoryOrList(
    bool showCategoryChips,
    List<FloxExtensionItem> items,
  ) {
    if (showCategoryChips && _apiCategories.isNotEmpty) {
      final selectedIdx =
          _apiCategories.indexWhere((c) => c.id == _selectedApiCategory);
      final targetIdx = selectedIdx >= 0 ? selectedIdx : 0;
      if (_moveFocusTo(_categoryChipNodeAt(targetIdx), alignment: 0.5)) {
        return true;
      }
      for (int i = 0; i < _apiCategories.length; i++) {
        if (_moveFocusTo(_categoryChipNodeAt(i), alignment: 0.5)) {
          return true;
        }
      }
    }
    return _focusFirstListControl(items);
  }

  bool _focusFirstListControl(List<FloxExtensionItem> items) {
    if (_moveFocusTo(_metadataFocusNode, alignment: 0.1)) {
      return true;
    }
    for (final item in items) {
      final nodes = _cardFocusNodes[_cardFocusKey(item)];
      if (_moveFocusTo(nodes?.info, alignment: 0.2)) {
        return true;
      }
    }
    return false;
  }

  bool _focusCardColumn(
    FloxExtensionItem item,
    _AddonCardColumn column,
  ) {
    final nodes = _cardFocusNodes[_cardFocusKey(item)];
    if (nodes == null) return false;
    return switch (column) {
      _AddonCardColumn.info => _moveFocusTo(nodes.info),
      _AddonCardColumn.action =>
        _moveFocusTo(nodes.action) || _moveFocusTo(nodes.info),
      _AddonCardColumn.remove => (item.isInstalled && _moveFocusTo(nodes.remove)) ||
          _moveFocusTo(nodes.action) ||
          _moveFocusTo(nodes.info),
    };
  }

  bool _focusCardAtIndex(
    List<FloxExtensionItem> items,
    int targetIndex,
    _AddonCardColumn column, {
    required bool showLoadMore,
  }) {
    if (targetIndex < 0) {
      return _moveFocusTo(_metadataFocusNode, alignment: 0.1);
    }
    if (targetIndex >= items.length) {
      if (showLoadMore) {
        return _moveFocusTo(_loadMoreFocusNode, alignment: 0.8);
      }
      return false;
    }
    return _focusCardColumn(items[targetIndex], column);
  }

  bool _focusTopBarFromBelow(bool showCategoryChips) {
    if (showCategoryChips && _apiCategories.isNotEmpty) {
      final selectedIdx =
          _apiCategories.indexWhere((c) => c.id == _selectedApiCategory);
      final targetIdx = selectedIdx >= 0 ? selectedIdx : 0;
      if (_moveFocusTo(_categoryChipNodeAt(targetIdx), alignment: 0.5)) {
        return true;
      }
    }
    return _moveFocusTo(_manageFocusNode, alignment: 0.0);
  }

  KeyEventResult _handleTopBarKey(
    List<FocusNode> topBarNodes,
    int index,
    KeyEvent event, {
    required bool showCategoryChips,
    required List<FloxExtensionItem> items,
  }) {
    if (!_isDirectionalKeyEvent(event)) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (index + 1 < topBarNodes.length &&
          _moveFocusTo(topBarNodes[index + 1], alignment: 0.5)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (index - 1 >= 0 &&
          _moveFocusTo(topBarNodes[index - 1], alignment: 0.5)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (widget.showHeaderNav && widget.onBack != null) {
        if (_moveFocusTo(_backFocusNode, alignment: 0.0)) {
          return KeyEventResult.handled;
        }
      } else if (widget.showHeaderNav && widget.onHome != null) {
        if (_moveFocusTo(_homeFocusNode, alignment: 0.0)) {
          return KeyEventResult.handled;
        }
      } else if (widget.onMoveUpToTopTabs != null) {
        widget.onMoveUpToTopTabs!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_focusFirstCategoryOrList(showCategoryChips, items)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleCategoryChipKey(
    int index,
    KeyEvent event, {
    required List<FloxExtensionItem> items,
  }) {
    if (!_isDirectionalKeyEvent(event)) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (index + 1 < _apiCategories.length &&
          _moveFocusTo(_categoryChipNodeAt(index + 1), alignment: 0.5)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (index - 1 >= 0 &&
          _moveFocusTo(_categoryChipNodeAt(index - 1), alignment: 0.5)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return _moveFocusTo(_manageFocusNode, alignment: 0.0)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return _focusFirstListControl(items)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleCardKey(
    List<FloxExtensionItem> items,
    int itemIndex,
    _AddonCardColumn column,
    KeyEvent event, {
    required bool showLoadMore,
  }) {
    if (!_isDirectionalKeyEvent(event)) return KeyEventResult.ignored;
    final item = items[itemIndex];
    final nodes = _nodesForCard(item);
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowRight) {
      if (column == _AddonCardColumn.info) {
        return _moveFocusTo(nodes.action)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      if (column == _AddonCardColumn.action && item.isInstalled) {
        return _moveFocusTo(nodes.remove)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (column == _AddonCardColumn.remove) {
        return _moveFocusTo(nodes.action)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      if (column == _AddonCardColumn.action) {
        return _moveFocusTo(nodes.info)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return _focusCardAtIndex(
        items,
        itemIndex + 1,
        column,
        showLoadMore: showLoadMore,
      )
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return _focusCardAtIndex(
        items,
        itemIndex - 1,
        column,
        showLoadMore: showLoadMore,
      )
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  void _onParentalChanged() {
    if (!mounted) return;
    _hydratedCategories.clear();
    unawaited(_loadApiCategories());
    unawaited(_ensureCommunityCatalogLoaded(forceRefresh: true));
  }

  void _onRegistryChanged() {
    if (mounted) setState(() {});
  }

  String _manageLabel(FloxAddonManageCategory cat) {
    return switch (cat) {
      FloxAddonManageCategory.stremioAddons => 'Stremio Addons',
      FloxAddonManageCategory.cloudStreamRepos => 'CloudStream Repos',
      FloxAddonManageCategory.torrent => 'Torrent',
      FloxAddonManageCategory.external => 'External',
    };
  }

  String _sourceLabel(_AddonSourceTab tab) {
    return switch (tab) {
      _AddonSourceTab.installed => 'Installed',
      _AddonSourceTab.communityAvailable => 'Community / Available',
    };
  }

  String _typeLabel(_AddonTypeTab tab) {
    return switch (tab) {
      _AddonTypeTab.all => 'All',
      _AddonTypeTab.streams => 'Streams',
      _AddonTypeTab.catalog => 'Catalog',
      _AddonTypeTab.metadata => 'Metadata',
    };
  }

  String get _metadataProviderDisplay {
    final cur = FloxExtendedSettingsStore.metaCoreProvider.trim().toLowerCase();
    if (cur == 'tmdb') return 'TMDB';
    if (cur == 'mdblist') return 'MDBList';
    return 'Cinemeta • Recommended';
  }

  List<FloxExtensionItem> _rawItemsForCategory(FloxAddonManageCategory cat) {
    final base = switch (cat) {
      FloxAddonManageCategory.stremioAddons => AddonsRegistry.sharedStremioAddons
          .where((e) => e.sourceType != AddonSourceFilter.external)
          .toList(),
      FloxAddonManageCategory.cloudStreamRepos =>
        List<FloxExtensionItem>.from(AddonsRegistry.sharedCloudStreamRepos),
      FloxAddonManageCategory.torrent =>
        List<FloxExtensionItem>.from(AddonsRegistry.sharedTorrentEngines),
      FloxAddonManageCategory.external => AddonsRegistry.sharedStremioAddons
          .where((e) => e.sourceType == AddonSourceFilter.external)
          .toList(),
    };
    return base.where(StremioAddonsCatalogService.isAddonAllowed).toList();
  }

  String _canonicalUrl(String raw) {
    final norm = FloxExtensionItem.normalizeAddonUrl(raw).toLowerCase();
    return norm.endsWith('/') ? norm.substring(0, norm.length - 1) : norm;
  }

  void _syncLiveItemsWithRegistry() {
    if (_liveStremioItems.isEmpty) return;
    final installedById = <String, FloxExtensionItem>{};
    final installedByUrl = <String, FloxExtensionItem>{};
    for (final reg in AddonsRegistry.sharedStremioAddons) {
      if (reg.isInstalled) {
        installedById[reg.id] = reg;
        installedByUrl[_canonicalUrl(reg.url)] = reg;
      }
    }
    for (final item in _liveStremioItems) {
      final match = installedById[item.id] ?? installedByUrl[_canonicalUrl(item.url)];
      if (match != null) {
        item.isInstalled = match.isInstalled;
        item.isEnabled = match.isEnabled;
      } else {
        item.isInstalled = false;
        item.isEnabled = false;
      }
    }
  }

  bool _matchesType(FloxExtensionItem item, _AddonTypeTab typeTab) {
    if (typeTab == _AddonTypeTab.all) return true;
    final upperBadges = item.badges.map((b) => b.toUpperCase()).toList();
    final res = item.resources.map((r) => r.toLowerCase()).toList();
    return switch (typeTab) {
      _AddonTypeTab.all => true,
      _AddonTypeTab.streams => item.providesStreams,
      _AddonTypeTab.catalog =>
        res.any((r) => r.contains('catalog')) ||
            upperBadges.any((b) => b.contains('CATALOG')),
      _AddonTypeTab.metadata =>
        res.any((r) => r.contains('meta')) ||
            upperBadges.any((b) => b.contains('META')),
    };
  }

  bool get _isLiveStremioCommunityMode =>
      _manageCategory == FloxAddonManageCategory.stremioAddons &&
      _sourceTab == _AddonSourceTab.communityAvailable;

  bool _matchesSearch(FloxExtensionItem item, String q) {
    if (q.isEmpty) return true;
    final hay =
        '${item.name} ${item.description} ${item.categoryLabel} ${item.badges.join(' ')} ${item.types.join(' ')}'
            .toLowerCase();
    return hay.contains(q);
  }

  List<FloxExtensionItem> get _filteredItems {
    final q = _searchQuery.trim().toLowerCase();
    if (_isLiveStremioCommunityMode && _liveStremioItems.isNotEmpty) {
      _syncLiveItemsWithRegistry();
      return _liveStremioItems
          .where(StremioAddonsCatalogService.isAddonAllowed)
          .where((item) => _matchesType(item, _typeTab))
          .where((item) => _matchesSearch(item, q))
          .toList();
    }
    final base = _rawItemsForCategory(_manageCategory);
    return base.where((item) {
      final matchesSource = switch (_sourceTab) {
        _AddonSourceTab.installed => item.isInstalled,
        _AddonSourceTab.communityAvailable => true,
      };
      if (!matchesSource) return false;
      if (!_matchesType(item, _typeTab)) return false;
      if (!_matchesSearch(item, q)) return false;
      return true;
    }).toList();
  }

  List<FloxExtensionItem> get _installedAddonsForUpdate {
    final seen = <String>{};
    final out = <FloxExtensionItem>[];
    for (final list in [
      AddonsRegistry.sharedStremioAddons,
      AddonsRegistry.sharedTorrentEngines,
      AddonsRegistry.sharedCloudStreamRepos,
    ]) {
      for (final item in list) {
        if (!item.isInstalled) continue;
        final key = '${item.id}|${_canonicalUrl(item.url)}';
        if (seen.add(key)) out.add(item);
      }
    }
    return out;
  }

  Future<void> _updateAllInstalledAddons() async {
    if (_isUpdatingAll) return;
    final targets = _installedAddonsForUpdate;
    if (targets.isEmpty) {
      _showToast('No installed addons to update.');
      return;
    }

    setState(() {
      _isUpdatingAll = true;
      _updateCompleted = 0;
      _updateTotal = targets.length;
    });

    int updatedCount = 0;
    int upToDateCount = 0;
    int failedCount = 0;

    for (final item in targets) {
      final normUrl = FloxExtensionItem.normalizeAddonUrl(item.url);
      if (!normUrl.startsWith('http')) {
        upToDateCount++;
        if (mounted) {
          setState(() => _updateCompleted++);
        }
        continue;
      }
      try {
        final res = await FloxIptvIngestionService.resilientGet(
          FloxIptvIngestionService.proxiedUri(normUrl).toString(),
          timeout: const Duration(seconds: 6),
        );
        if (res.statusCode == 200) {
          final data = jsonDecode(
            utf8.decode(res.bodyBytes, allowMalformed: true),
          );
          if (data is Map<String, dynamic>) {
            final meta = FloxExtensionItem.parseStremioManifestMetadata(
              data,
              fallbackId: item.id,
              fallbackName: item.name,
              fallbackVersion: item.version,
              fallbackDescription: item.description,
            );
            final changed = meta.version != item.version ||
                meta.description != item.description ||
                meta.resources.join(',') != item.resources.join(',') ||
                meta.types.join(',') != item.types.join(',');
            item.version = meta.version;
            item.description = meta.description;
            if (meta.badges.isNotEmpty) item.badges = meta.badges;
            if (meta.resources.isNotEmpty) item.resources = meta.resources;
            if (meta.types.isNotEmpty) item.types = meta.types;
            if (meta.idPrefixes.isNotEmpty) item.idPrefixes = meta.idPrefixes;
            if (AddonsRegistry.sharedCloudStreamRepos.contains(item)) {
              item.pluginNames =
                  await FloxQrImportService.fetchCloudStreamPluginsFromRepo(
                normUrl,
              );
            }
            if (changed) {
              updatedCount++;
            } else {
              upToDateCount++;
            }
          } else {
            failedCount++;
          }
        } else {
          failedCount++;
        }
      } catch (_) {
        failedCount++;
      }
      if (mounted) {
        setState(() => _updateCompleted++);
      }
    }

    await FloxProfileStorage.saveAddons();
    AddonsRegistry.notifyChanged();
    if (!mounted) return;
    setState(() => _isUpdatingAll = false);

    final parts = <String>[
      'Updated $updatedCount ${updatedCount == 1 ? 'addon' : 'addons'}',
      '$upToDateCount already up to date',
      if (failedCount > 0) '$failedCount failed',
    ];
    _showToast(parts.join(' • '), isError: failedCount > 0 && updatedCount == 0);
  }

  List<FloxExtensionItem> get _filteredUninstalledItems =>
      _filteredItems.where((e) => !e.isInstalled).toList();

  Future<void> _loadApiCategories() async {
    final cats = await StremioAddonsCatalogService.fetchCategories();
    if (!mounted) return;
    setState(() {
      _apiCategories = cats;
      if (!cats.any((c) => c.id == _selectedApiCategory)) {
        _selectedApiCategory = 'all';
      }
    });
  }

  Future<void> _ensureCommunityCatalogLoaded({bool forceRefresh = false}) async {
    if (_isFetchingCommunity) return;
    if (!forceRefresh &&
        _sourceTab != _AddonSourceTab.communityAvailable &&
        _manageCategory != FloxAddonManageCategory.external) {
      return;
    }

    if (_manageCategory == FloxAddonManageCategory.stremioAddons &&
        _sourceTab == _AddonSourceTab.communityAvailable) {
      setState(() => _isFetchingCommunity = true);
      try {
        final page = await StremioAddonsCatalogService.fetchAddonsPage(
          category: _selectedApiCategory,
          search: _searchQuery,
        );
        if (!mounted) return;
        setState(() {
          _liveStremioItems = page.items;
          _nextCursor = page.nextCursor;
          _hasMoreCommunity = page.hasMore;
          _usingFallbackCatalog = page.fromFallback;
          _syncLiveItemsWithRegistry();
          _hydratedCategories.add(_manageCategory);
        });
      } finally {
        if (mounted) {
          setState(() => _isFetchingCommunity = false);
        }
      }
      return;
    }

    if (!forceRefresh && _hydratedCategories.contains(_manageCategory)) {
      return;
    }
    setState(() => _isFetchingCommunity = true);
    try {
      await FloxPlaybackProviderService.fetchCommunityCatalogForCategory(
        _manageCategory,
        forceRefresh: forceRefresh,
      );
      _hydratedCategories.add(_manageCategory);
    } finally {
      if (mounted) {
        setState(() => _isFetchingCommunity = false);
      }
    }
  }

  Future<void> _loadMoreCommunityAddons() async {
    if (_isLoadingMoreCommunity || !_hasMoreCommunity || _nextCursor == null) {
      return;
    }
    setState(() => _isLoadingMoreCommunity = true);
    try {
      final page = await StremioAddonsCatalogService.fetchAddonsPage(
        cursor: _nextCursor,
        category: _selectedApiCategory,
        search: _searchQuery,
      );
      if (!mounted) return;
      final existingUrls =
          _liveStremioItems.map((e) => _canonicalUrl(e.url)).toSet();
      final additions = page.items
          .where((e) => existingUrls.add(_canonicalUrl(e.url)))
          .toList();
      setState(() {
        _liveStremioItems = [..._liveStremioItems, ...additions];
        _nextCursor = page.nextCursor;
        _hasMoreCommunity = page.hasMore;
        _syncLiveItemsWithRegistry();
      });
    } finally {
      if (mounted) {
        setState(() => _isLoadingMoreCommunity = false);
      }
    }
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? const Color(0xFF7F1D1D) : _pillBg,
        duration: const Duration(seconds: 4),
        content: ExcludeFocus(
          child: IgnorePointer(
            child: Text(message),
          ),
        ),
      ),
    );
  }

  Future<void> _pickManageCategory() async {
    final picked = await _showPickerModal<FloxAddonManageCategory>(
      title: 'MANAGE ADDON SOURCE',
      options: [
        for (final cat in FloxAddonManageCategory.values)
          (value: cat, label: _manageLabel(cat)),
      ],
      selected: _manageCategory,
    );
    if (picked == null || !mounted) return;
    setState(() => _manageCategory = picked);
    if (_sourceTab == _AddonSourceTab.communityAvailable ||
        picked == FloxAddonManageCategory.external) {
      unawaited(_ensureCommunityCatalogLoaded());
    }
  }

  Future<void> _pickSourceTab() async {
    final picked = await _showPickerModal<_AddonSourceTab>(
      title: 'ADDON CATALOG SOURCE',
      options: [
        for (final src in _AddonSourceTab.values)
          (value: src, label: _sourceLabel(src)),
      ],
      selected: _sourceTab,
    );
    if (picked == null || !mounted) return;
    setState(() => _sourceTab = picked);
    if (picked == _AddonSourceTab.communityAvailable) {
      unawaited(_ensureCommunityCatalogLoaded());
    }
  }

  Future<void> _pickTypeTab() async {
    final picked = await _showPickerModal<_AddonTypeTab>(
      title: 'FILTER BY ADDON TYPE',
      options: [
        for (final t in _AddonTypeTab.values) (value: t, label: _typeLabel(t)),
      ],
      selected: _typeTab,
    );
    if (picked == null || !mounted) return;
    setState(() => _typeTab = picked);
  }

  Future<void> _pickMetadataProvider() async {
    const options = [
      (value: 'Cinemeta', label: 'Cinemeta • Recommended'),
      (value: 'TMDB', label: 'TMDB'),
      (value: 'MDBList', label: 'MDBList'),
    ];
    final current = FloxExtendedSettingsStore.metaCoreProvider.trim().toLowerCase() ==
            'tmdb'
        ? 'TMDB'
        : (FloxExtendedSettingsStore.metaCoreProvider.trim().toLowerCase() ==
                'mdblist'
            ? 'MDBList'
            : 'Cinemeta');
    final picked = await _showPickerModal<String>(
      title: 'METADATA PROVIDER',
      options: options,
      selected: current,
    );
    if (picked == null || !mounted) return;
    FloxExtendedSettingsStore.metaCoreProvider = picked;
    FloxExtendedSettingsStore.notifyChanged();
    await FloxProfileStorage.saveExtendedSettings();
    _showToast('Metadata provider set to $_metadataProviderDisplay.');
  }

  Future<T?> _showPickerModal<T>({
    required String title,
    required List<({T value, String label})> options,
    required T selected,
  }) {
    return showFloxFilterBoxDialog<T>(
      context: context,
      title: title,
      currentValue: selected,
      options: [
        for (final opt in options)
          FloxFilterBoxOption<T>(
            value: opt.value,
            label: opt.label,
          ),
      ],
    );
  }

  Future<void> _installSingle(FloxExtensionItem item) async {
    if (_installingIds.contains(item.id)) return;
    setState(() => _installingIds.add(item.id));
    try {
      final installed =
          await FloxPlaybackProviderService.installAddonWithManifestFetch(
        item,
        category: _manageCategory,
      );
      if (!mounted) return;
      final debrid = FloxSettingsStore.activeDebrid;
      final debridSuffix = (installed.needsDebrid && debrid != null)
          ? ' (${debrid.name} linked)'
          : '';
      _showToast('Installed & enabled ${installed.name}$debridSuffix.');
    } catch (e) {
      _showToast('Failed to install ${item.name}: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _installingIds.remove(item.id));
      }
    }
  }

  Future<void> _installAllFiltered() async {
    if (_isBatchInstalling) return;
    final targets = _filteredUninstalledItems;
    if (targets.isEmpty) return;

    setState(() {
      _isBatchInstalling = true;
      _batchCompleted = 0;
      _batchTotal = targets.length;
    });
    try {
      final installedCount =
          await FloxPlaybackProviderService.batchInstallAddons(
        targets,
        category: _manageCategory,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _batchCompleted = done;
              _batchTotal = total;
            });
          }
        },
      );
      if (!mounted) return;
      _showToast('Installed & enabled $installedCount addons.');
    } catch (e) {
      _showToast('Batch install encountered an error: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isBatchInstalling = false;
          _batchCompleted = 0;
          _batchTotal = 0;
        });
      }
    }
  }

  Future<void> _removeInstalledAddon(FloxExtensionItem item) async {
    for (final list in [
      AddonsRegistry.sharedStremioAddons,
      AddonsRegistry.sharedTorrentEngines,
      AddonsRegistry.sharedCloudStreamRepos,
    ]) {
      for (final reg in list) {
        if (reg.id == item.id ||
            _canonicalUrl(reg.url) == _canonicalUrl(item.url)) {
          reg.isInstalled = false;
          reg.isEnabled = false;
        }
      }
    }
    setState(() {
      item.isInstalled = false;
      item.isEnabled = false;
    });
    final cardNodes = _cardFocusNodes[_cardFocusKey(item)];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_moveFocusTo(cardNodes?.action)) {
        _moveFocusTo(cardNodes?.info);
      }
    });
    AddonsRegistry.notifyChanged();
    await FloxProfileStorage.saveAddons();
    _showToast('Removed ${item.name}.');
  }

  Future<void> _toggleInstalledAddon(FloxExtensionItem item) async {
    setState(() {
      item.isEnabled = !item.isEnabled;
    });
    AddonsRegistry.notifyChanged();
    await FloxProfileStorage.saveAddons();
    _showToast(
      '${item.name} ${item.isEnabled ? 'enabled' : 'disabled'}.',
    );
  }

  Future<void> _showInstalledAddonActions(FloxExtensionItem item) async {
    final action = await _showPickerModal<String>(
      title: item.name.toUpperCase(),
      options: [
        (
          value: 'toggle',
          label: item.isEnabled ? 'Disable Addon (OFF)' : 'Enable Addon (ON)',
        ),
        const (value: 'refresh', label: 'Refresh Live Manifest / Plugins'),
        const (value: 'copy', label: 'Copy Addon URL to Clipboard'),
        const (value: 'uninstall', label: 'Uninstall Addon'),
      ],
      selected: 'toggle',
    );
    if (action == null || !mounted) return;

    if (action == 'toggle') {
      await _toggleInstalledAddon(item);
    } else if (action == 'refresh') {
      await _installSingle(item);
    } else if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: item.url));
      _showToast('Copied ${item.name} URL to clipboard.');
    } else if (action == 'uninstall') {
      setState(() {
        item.isInstalled = false;
        item.isEnabled = false;
      });
      AddonsRegistry.notifyChanged();
      await FloxProfileStorage.saveAddons();
      _showToast('Uninstalled ${item.name}.');
    }
  }

  Future<void> _openAddCustomAddonDialog() async {
    final urlCtrl = TextEditingController();
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => PopScope(
        canPop: true,
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
              Navigator.pop(ctx);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: AlertDialog(
            backgroundColor: const Color(0xFF131824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: _coral),
            ),
            title: const Text(
              'Add Custom Addon / Repo',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Paste any Stremio manifest.json (https:// or stremio://) or CloudStream repo.json / CS.json URL. Compatible Debrid addons auto-attach your connected RD/TorBox token.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: FloxTypography.subtitleSize,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TvClickToEditField(
                    controller: urlCtrl,
                    hint: 'https://.../manifest.json or .../repo.json',
                    fillColor: _cardSurface,
                    onSubmitted: (_) async {
                      final raw = urlCtrl.text.trim();
                      if (raw.isEmpty) return;
                      Navigator.pop(ctx);
                      await _installCustomUrl(raw);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white60),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _coral,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final raw = urlCtrl.text.trim();
                  if (raw.isEmpty) return;
                  Navigator.pop(ctx);
                  await _installCustomUrl(raw);
                },
                child: const Text('Fetch & Install'),
              ),
            ],
          ),
        ),
      ),
    );
    urlCtrl.dispose();
  }

  Future<void> _installCustomUrl(String rawUrl) async {
    final normalized = FloxExtensionItem.normalizeAddonUrl(rawUrl);
    if (!normalized.startsWith('http')) {
      _showToast('Enter a valid https:// or stremio:// URL.', isError: true);
      return;
    }
    final lower = normalized.toLowerCase();
    final isRepo = lower.endsWith('repo.json') || lower.endsWith('cs.json');
    final targetCat = isRepo
        ? FloxAddonManageCategory.cloudStreamRepos
        : (_manageCategory == FloxAddonManageCategory.cloudStreamRepos
            ? FloxAddonManageCategory.stremioAddons
            : _manageCategory);

    final uri = Uri.tryParse(normalized);
    final seed = FloxExtensionItem(
      id: 'custom_${normalized.hashCode.abs()}',
      name: uri?.host.isNotEmpty == true ? uri!.host : 'Custom Addon',
      version: 'v1.0.0',
      categoryLabel: isRepo ? 'Custom CloudStream Repo' : 'Custom Addon',
      badges: isRepo ? const ['CATALOG', 'STREAMS'] : const ['STREAMS'],
      description: normalized,
      url: normalized,
      sourceType: targetCat == FloxAddonManageCategory.external
          ? AddonSourceFilter.external
          : AddonSourceFilter.community,
      needsDebrid: lower.contains('torrentio') ||
          lower.contains('comet') ||
          lower.contains('mediafusion') ||
          lower.contains('knightcrawler') ||
          lower.contains('aiostreams') ||
          lower.contains('debrid'),
      isInstalled: false,
      isEnabled: false,
    );

    setState(() {
      _manageCategory = targetCat;
      _sourceTab = _AddonSourceTab.installed;
      _installingIds.add(seed.id);
    });
    try {
      final installed =
          await FloxPlaybackProviderService.installAddonWithManifestFetch(
        seed,
        category: targetCat,
      );
      _showToast('Installed ${installed.name} (${installed.version}).');
    } catch (e) {
      _showToast('Failed to install custom URL: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _installingIds.remove(seed.id));
      }
    }
  }

  Future<void> _openOverflowMenu() async {
    final choice = await _showPickerModal<String>(
      title: 'ADDONS BACKUP & CATALOG TOOLS',
      options: const [
        (value: 'update_all', label: 'Update All Installed Addons'),
        (value: 'refresh', label: 'Refresh Live Community Catalog'),
        (value: 'export', label: 'Export Addons Backup (JSON)'),
        (value: 'import', label: 'Import Addons Backup (JSON)'),
      ],
      selected: 'update_all',
    );
    if (choice == null || !mounted) return;

    if (choice == 'update_all') {
      await _updateAllInstalledAddons();
    } else if (choice == 'refresh') {
      setState(() => _sourceTab = _AddonSourceTab.communityAvailable);
      await _ensureCommunityCatalogLoaded(forceRefresh: true);
      _showToast('Community catalog refreshed for ${_manageLabel(_manageCategory)}.');
    } else if (choice == 'export') {
      final jsonText = FloxPlaybackProviderService.exportAddonsBackupJson();
      await Clipboard.setData(ClipboardData(text: jsonText));
      if (!mounted) return;
      await showFloxDialogWithFocusRestore<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF131824),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: _purple.withValues(alpha: 0.7)),
          ),
          title: const Text(
            'Addons Backup Exported',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: 520,
            height: 280,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Copied full JSON backup to clipboard:',
                  style: TextStyle(color: _mint, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: SingleChildScrollView(
                    child: SelectableText(
                      jsonText,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } else if (choice == 'import') {
      final ctrl = TextEditingController();
      try {
        final clip = await Clipboard.getData(Clipboard.kTextPlain);
        if (clip?.text != null &&
            (clip!.text!.trim().startsWith('{') ||
                clip.text!.trim().startsWith('['))) {
          ctrl.text = clip.text!;
        }
      } catch (_) {}
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      await showFloxDialogWithFocusRestore<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF131824),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: kFloxTvAccent),
          ),
          title: const Text(
            'Import Addons Backup (JSON)',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: 520,
            child: TvClickToEditField(
              controller: ctrl,
              maxLines: 8,
              hint: 'Paste exported OmiaTV Addons JSON backup here...',
              fillColor: _cardSurface,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.white60),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kFloxTvAccent,
                foregroundColor: Colors.black,
              ),
              onPressed: () async {
                final text = ctrl.text.trim();
                if (text.isEmpty) return;
                try {
                  final count =
                      await FloxPlaybackProviderService.importAddonsBackupJson(
                    text,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  _showToast('Restored $count addons from JSON backup.');
                } catch (e) {
                  _showToast('Invalid JSON backup: $e', isError: true);
                }
              },
              child: const Text('Restore Backup'),
            ),
          ],
        ),
      );
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = FloxExtendedSettingsStore.effectiveAccent;
    final items = _filteredItems;
    final uninstalledCount = _filteredUninstalledItems.length;
    final showCategoryChips =
        _manageCategory == FloxAddonManageCategory.stremioAddons &&
            _sourceTab == _AddonSourceTab.communityAvailable;
    final showLoadMore = _isLiveStremioCommunityMode && _hasMoreCommunity;
    final listCount = 1 + (items.isEmpty ? 1 : items.length) + (showLoadMore ? 1 : 0);

    final installedTotal = _installedAddonsForUpdate.length;
    final hasInstallAll = uninstalledCount > 0;
    final hasUpdateAll = installedTotal > 0;
    final topBarNodes = <FocusNode>[
      _manageFocusNode,
      _sourceFocusNode,
      _typeFocusNode,
      _searchFocusNode,
      if (hasUpdateAll) _updateAllFocusNode,
      if (hasInstallAll) _installAllFocusNode,
      _addAddonFocusNode,
      _overflowFocusNode,
    ];
    final searchIdx = 3;
    int nextIdx = 4;
    final updateAllIdx = hasUpdateAll ? nextIdx++ : -1;
    final installAllIdx = hasInstallAll ? nextIdx++ : -1;
    final addAddonIdx = nextIdx++;
    final overflowIdx = nextIdx;

    final hasHeaderNav =
        widget.showHeaderNav && (widget.onBack != null || widget.onHome != null);
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Universal slanted Back + Home header row (replaces old ≡ Menu button)
          Row(
            children: [
              if (hasHeaderNav) ...[
                FloxInnerBackHomeHeader(
                  backFocusNode: _backFocusNode,
                  homeFocusNode: _homeFocusNode,
                  onBack: widget.onBack,
                  onHome: widget.onHome,
                  onMoveRight: () =>
                      _moveFocusTo(_manageFocusNode, alignment: 0.0),
                  onMoveDown: () =>
                      _moveFocusTo(_manageFocusNode, alignment: 0.0),
                ),
                const SizedBox(width: 14),
              ],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                decoration: ShapeDecoration(
                  color: kFloxTvAccent.withValues(alpha: 0.16),
                  shape: FloxSlantedRoundedBorder(
                    radius: 8,
                    slant: kFloxSlantFactor,
                    side: BorderSide(
                      color: kFloxTvAccent.withValues(alpha: 0.55),
                      width: 1.1,
                    ),
                  ),
                ),
                child: Text(
                  'ADDONS',
                  style: TextStyle(
                    color: accent,
                    fontSize: FloxTypography.badgeSize,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Curated Stremio & Torrent/Debrid addons.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: FloxTypography.subtitleSize,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: ShapeDecoration(
                  color: _pillBg,
                  shape: FloxSlantedRoundedBorder(
                    radius: 8,
                    slant: kFloxSlantFactor,
                    side: BorderSide(
                      color: kFloxTvAccent.withValues(alpha: 0.28),
                    ),
                  ),
                ),
                child: Text(
                  _usingFallbackCatalog
                      ? 'Offline Catalog • stremio-addons.net'
                      : 'Community catalog • stremio-addons.net',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.70),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Horizontal D-pad Top Filter & Action Bar
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _TopDropdownPill(
                focusNode: _manageFocusNode,
                eyebrow: 'MANAGE',
                value: _manageLabel(_manageCategory),
                onKeyEvent: (_, event) => _handleTopBarKey(
                  topBarNodes,
                  0,
                  event,
                  showCategoryChips: showCategoryChips,
                  items: items,
                ),
                onTap: _pickManageCategory,
              ),
              _TopDropdownPill(
                focusNode: _sourceFocusNode,
                eyebrow: 'SOURCE',
                value: _sourceLabel(_sourceTab),
                onKeyEvent: (_, event) => _handleTopBarKey(
                  topBarNodes,
                  1,
                  event,
                  showCategoryChips: showCategoryChips,
                  items: items,
                ),
                onTap: _pickSourceTab,
              ),
              _TopDropdownPill(
                focusNode: _typeFocusNode,
                eyebrow: 'TYPE',
                value: _typeLabel(_typeTab),
                onKeyEvent: (_, event) => _handleTopBarKey(
                  topBarNodes,
                  2,
                  event,
                  showCategoryChips: showCategoryChips,
                  items: items,
                ),
                onTap: _pickTypeTab,
              ),
              FloxSearchBar(
                width: 230,
                height: 36,
                controller: _searchCtrl,
                focusNode: _searchFocusNode,
                hintText: 'Search addons',
                accentColor: accent,
                onMoveUp: widget.onMoveUpToTopTabs,
                onMoveLeft: () => _moveFocusTo(
                  topBarNodes[searchIdx - 1],
                  alignment: 0.0,
                ),
                onMoveRight: () => _moveFocusTo(
                  topBarNodes[searchIdx + 1],
                  alignment: 0.0,
                ),
                onMoveDown: () => _focusFirstCategoryOrList(
                  showCategoryChips,
                  items,
                ),
                onChanged: (v) {
                  if (mounted) {
                    setState(() => _searchQuery = v.trim());
                  }
                },
                onClear: () {
                  if (mounted) {
                    setState(() => _searchQuery = '');
                  }
                },
              ),
              if (hasUpdateAll)
                _PrimaryPillButton(
                  focusNode: _updateAllFocusNode,
                  label: _isUpdatingAll
                      ? 'Updating $_updateCompleted/$_updateTotal...'
                      : 'Update All ($installedTotal)',
                  icon: Icons.system_update_alt_rounded,
                  fillColor: _mint,
                  foregroundColor: const Color(0xFF06121E),
                  onKeyEvent: (_, event) => _handleTopBarKey(
                    topBarNodes,
                    updateAllIdx,
                    event,
                    showCategoryChips: showCategoryChips,
                    items: items,
                  ),
                  onTap: _isUpdatingAll ? () {} : _updateAllInstalledAddons,
                ),
              if (hasInstallAll)
                _PrimaryPillButton(
                  focusNode: _installAllFocusNode,
                  label: _isBatchInstalling
                      ? 'Installing $_batchCompleted/$_batchTotal...'
                      : 'Install All ($uninstalledCount)',
                  icon: Icons.download_done_rounded,
                  fillColor: _purple,
                  foregroundColor: Colors.white,
                  onKeyEvent: (_, event) => _handleTopBarKey(
                    topBarNodes,
                    installAllIdx,
                    event,
                    showCategoryChips: showCategoryChips,
                    items: items,
                  ),
                  onTap: _isBatchInstalling ? () {} : _installAllFiltered,
                ),
              _PrimaryPillButton(
                focusNode: _addAddonFocusNode,
                label: '+ Add addon',
                fillColor: _coral,
                foregroundColor: Colors.white,
                onKeyEvent: (_, event) => _handleTopBarKey(
                  topBarNodes,
                  addAddonIdx,
                  event,
                  showCategoryChips: showCategoryChips,
                  items: items,
                ),
                onTap: _openAddCustomAddonDialog,
              ),
              _BarIconButton(
                focusNode: _overflowFocusNode,
                icon: Icons.more_horiz_rounded,
                tooltip: 'Export / Import backup',
                onKeyEvent: (_, event) => _handleTopBarKey(
                  topBarNodes,
                  overflowIdx,
                  event,
                  showCategoryChips: showCategoryChips,
                  items: items,
                ),
                onTap: _openOverflowMenu,
              ),
            ],
          ),

          // Category Chips Row (from stremio-addons.net/api/v0/categories + quick filters)
          if (showCategoryChips) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 36,
              child: ListView.separated(
                clipBehavior: Clip.none,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                itemCount: _apiCategories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, idx) {
                  final cat = _apiCategories[idx];
                  final isSelected = _selectedApiCategory == cat.id;
                  return FloxTvFocusable(
                    focusNode: _categoryChipNodeAt(idx),
                    borderRadius: BorderRadius.circular(12),
                    onKeyEvent: (_, event) => _handleCategoryChipKey(
                      idx,
                      event,
                      items: items,
                    ),
                    onTap: () {
                      if (_selectedApiCategory == cat.id) return;
                      setState(() => _selectedApiCategory = cat.id);
                      unawaited(_ensureCommunityCatalogLoaded(forceRefresh: true));
                    },
                    builder: (_, focused) => AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      decoration: ShapeDecoration(
                        color: focused
                            ? kFloxTvFocusFill
                            : (isSelected
                                ? kFloxTvAccent.withValues(alpha: 0.22)
                                : _pillBg),
                        shape: FloxSlantedRoundedBorder(
                          radius: 10,
                          slant: kFloxSlantFactor,
                          side: BorderSide(
                            color: focused
                                ? kFloxTvAccent
                                : (isSelected
                                    ? kFloxTvAccent
                                    : kFloxTvAccent.withValues(alpha: 0.24)),
                            width: focused ? 2.0 : 1.0,
                          ),
                        ),
                        shadows: focused ? kFloxTvDoubleRingShadows : null,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        cat.count != null
                            ? '${cat.label} (${cat.count})'
                            : cat.label,
                        style: TextStyle(
                          color: focused
                              ? kFloxTvInvertedText
                              : (isSelected ? accent : Colors.white70),
                          fontSize: 11.5,
                          fontWeight: isSelected || focused
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],

          if (_isFetchingCommunity || _isBatchInstalling || _isUpdatingAll) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _isUpdatingAll && _updateTotal > 0
                    ? (_updateCompleted / _updateTotal)
                    : (_isBatchInstalling && _batchTotal > 0
                        ? (_batchCompleted / _batchTotal)
                        : null),
                minHeight: 4,
                backgroundColor: Colors.white12,
                color: _isUpdatingAll
                    ? _mint
                    : (_isBatchInstalling ? _purple : accent),
              ),
            ),
          ],

          const SizedBox(height: 10),

          // Lazy Scrollable body: Metadata Provider Card + Addons list
          Expanded(
            child: ListView.builder(
              controller: _listScrollController,
              padding: const EdgeInsets.only(right: 6, bottom: 28),
              itemCount: listCount,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _MetadataProviderCard(
                      focusNode: _metadataFocusNode,
                      providerLabel: _metadataProviderDisplay,
                      onKeyEvent: (_, event) {
                        if (!_isDirectionalKeyEvent(event)) {
                          return KeyEventResult.ignored;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          return _focusTopBarFromBelow(showCategoryChips)
                              ? KeyEventResult.handled
                              : KeyEventResult.ignored;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          if (items.isNotEmpty &&
                              _focusCardAtIndex(
                                items,
                                0,
                                _AddonCardColumn.info,
                                showLoadMore: showLoadMore,
                              )) {
                            return KeyEventResult.handled;
                          }
                          if (showLoadMore &&
                              _moveFocusTo(_loadMoreFocusNode, alignment: 0.8)) {
                            return KeyEventResult.handled;
                          }
                        }
                        return KeyEventResult.ignored;
                      },
                      onTap: _pickMetadataProvider,
                    ),
                  );
                }
                if (items.isEmpty) {
                  if (index == 1) {
                    return Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: _cardSurface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _sourceTab == _AddonSourceTab.installed
                                ? 'No installed addons match this filter'
                                : 'No community addons found for this filter',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _sourceTab == _AddonSourceTab.installed
                                ? 'Switch SOURCE to Community / Available to browse curated registries or tap + Add addon.'
                                : 'Tap Refresh from the overflow menu or clear your type/search filter.',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: FloxTypography.subtitleSize,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                }
                final itemIdx = index - 1;
                if (itemIdx >= 0 && itemIdx < items.length) {
                  final item = items[itemIdx];
                  final cardNodes = _nodesForCard(item);
                  return RepaintBoundary(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _DebrifyAddonCard(
                        item: item,
                        isInstalling: _installingIds.contains(item.id),
                        infoFocusNode: cardNodes.info,
                        actionFocusNode: cardNodes.action,
                        removeFocusNode: cardNodes.remove,
                        onInfoKeyEvent: (_, event) => _handleCardKey(
                          items,
                          itemIdx,
                          _AddonCardColumn.info,
                          event,
                          showLoadMore: showLoadMore,
                        ),
                        onActionKeyEvent: (_, event) => _handleCardKey(
                          items,
                          itemIdx,
                          _AddonCardColumn.action,
                          event,
                          showLoadMore: showLoadMore,
                        ),
                        onRemoveKeyEvent: (_, event) => _handleCardKey(
                          items,
                          itemIdx,
                          _AddonCardColumn.remove,
                          event,
                          showLoadMore: showLoadMore,
                        ),
                        onTapCard: () {
                          if (item.isInstalled) {
                            unawaited(_showInstalledAddonActions(item));
                          } else {
                            unawaited(_installSingle(item));
                          }
                        },
                        onActionTap: () {
                          if (item.isInstalled) {
                            unawaited(_toggleInstalledAddon(item));
                          } else {
                            unawaited(_installSingle(item));
                          }
                        },
                        onRemoveTap: item.isInstalled
                            ? () => unawaited(_removeInstalledAddon(item))
                            : null,
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: _PrimaryPillButton(
                      focusNode: _loadMoreFocusNode,
                      label: _isLoadingMoreCommunity
                          ? 'Loading more addons...'
                          : 'Load More Community Addons',
                      icon: Icons.expand_more_rounded,
                      fillColor: _pillBg,
                      foregroundColor: accent,
                      onKeyEvent: (_, event) {
                        if (!_isDirectionalKeyEvent(event)) {
                          return KeyEventResult.ignored;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          if (items.isNotEmpty &&
                              _focusCardAtIndex(
                                items,
                                items.length - 1,
                                _AddonCardColumn.info,
                                showLoadMore: showLoadMore,
                              )) {
                            return KeyEventResult.handled;
                          }
                          return _moveFocusTo(_metadataFocusNode, alignment: 0.1)
                              ? KeyEventResult.handled
                              : KeyEventResult.ignored;
                        }
                        return KeyEventResult.ignored;
                      },
                      onTap: _isLoadingMoreCommunity
                          ? () {}
                          : () => unawaited(_loadMoreCommunityAddons()),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TopDropdownPill extends StatelessWidget {
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final String eyebrow;
  final String value;
  final VoidCallback onTap;

  const _TopDropdownPill({
    this.focusNode,
    this.onKeyEvent,
    required this.eyebrow,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onKeyEvent: onKeyEvent,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
        decoration: ShapeDecoration(
          color: focused ? kFloxTvFocusFill : kFloxGlassSurfaceSubtle,
          shape: FloxSlantedRoundedBorder(
            radius: 11,
            slant: kFloxSlantFactor,
            side: BorderSide(
              color: focused
                  ? kFloxTvAccent
                  : kFloxTvAccent.withValues(alpha: 0.34),
              width: focused ? 2.0 : 1.1,
            ),
          ),
          shadows: focused ? kFloxTvDoubleRingShadows : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  eyebrow,
                  style: TextStyle(
                    color: focused
                        ? kFloxTvInvertedText
                        : kFloxTvAccent.withValues(alpha: 0.85),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.0,
                  ),
                ),
                Text(
                  value,
                  style: TextStyle(
                    color: focused ? kFloxTvInvertedText : Colors.white,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: focused ? kFloxTvInvertedText : Colors.white70,
            ),
          ],
        ),
      ),
    );
  }
}

class _BarIconButton extends StatelessWidget {
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _BarIconButton({
    this.focusNode,
    this.onKeyEvent,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: FloxTvFocusable(
        focusNode: focusNode,
        onKeyEvent: onKeyEvent,
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          width: 44,
          height: 40,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: focused ? kFloxTvFocusFill : kFloxGlassSurfaceSubtle,
            shape: FloxSlantedRoundedBorder(
              radius: 11,
              slant: kFloxSlantFactor,
              side: BorderSide(
                color: focused
                    ? kFloxTvAccent
                    : kFloxTvAccent.withValues(alpha: 0.34),
                width: focused ? 2.0 : 1.1,
              ),
            ),
            shadows: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Icon(
            icon,
            size: 19,
            color: focused ? kFloxTvInvertedText : Colors.white70,
          ),
        ),
      ),
    );
  }
}

class _PrimaryPillButton extends StatelessWidget {
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final String label;
  final IconData? icon;
  final Color fillColor;
  final Color foregroundColor;
  final VoidCallback onTap;

  const _PrimaryPillButton({
    this.focusNode,
    this.onKeyEvent,
    required this.label,
    this.icon,
    required this.fillColor,
    required this.foregroundColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onKeyEvent: onKeyEvent,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: ShapeDecoration(
          color: focused ? kFloxTvFocusFill : fillColor.withValues(alpha: 0.85),
          shape: FloxSlantedRoundedBorder(
            radius: 11,
            slant: kFloxSlantFactor,
            side: BorderSide(
              color: focused
                  ? kFloxTvAccent
                  : kFloxTvAccent.withValues(alpha: 0.38),
              width: focused ? 2.0 : 1.0,
            ),
          ),
          shadows: focused ? kFloxTvDoubleRingShadows : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 16,
                color: focused ? kFloxTvInvertedText : foregroundColor,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: focused ? kFloxTvInvertedText : foregroundColor,
                fontSize: FloxTypography.subtitleSize,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetadataProviderCard extends StatelessWidget {
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final String providerLabel;
  final VoidCallback onTap;

  const _MetadataProviderCard({
    this.focusNode,
    this.onKeyEvent,
    required this.providerLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const cyan = kFloxTvAccent;
    return FloxTvFocusable(
      focusNode: focusNode,
      onKeyEvent: onKeyEvent,
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      builder: (_, focused) => FloxCurvedPanel(
        focused: focused,
        backgroundColor:
            focused ? const Color(0x2800D4FF) : kFloxGlassSurface,
        padding: const EdgeInsets.all(16),
        radius: 16,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: ShapeDecoration(
                color: cyan.withValues(alpha: 0.14),
                shape: FloxSlantedRoundedBorder(
                  radius: 10,
                  slant: kFloxSlantFactor,
                  side: BorderSide(color: cyan.withValues(alpha: 0.45)),
                ),
              ),
              child: const Icon(
                Icons.auto_awesome_rounded,
                size: 20,
                color: cyan,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Metadata provider',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: FloxTypography.bodyTitleSize,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: cyan.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: cyan.withValues(alpha: 0.4)),
                        ),
                        child: const Text(
                          'META',
                          style: TextStyle(
                            color: cyan,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Used to enrich details from Trakt, Simkl and MDBList.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: FloxTypography.subtitleSize,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: ShapeDecoration(
                color: kFloxGlassSurfaceSubtle,
                shape: FloxSlantedRoundedBorder(
                  radius: 10,
                  slant: kFloxSlantFactor,
                  side: BorderSide(
                    color: focused ? cyan : cyan.withValues(alpha: 0.34),
                  ),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    providerLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.subtitleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: Colors.white70,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DebrifyAddonCard extends StatelessWidget {
  final FloxExtensionItem item;
  final bool isInstalling;
  final FocusNode? infoFocusNode;
  final FocusNode? actionFocusNode;
  final FocusNode? removeFocusNode;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onInfoKeyEvent;
  final KeyEventResult Function(FocusNode node, KeyEvent event)?
      onActionKeyEvent;
  final KeyEventResult Function(FocusNode node, KeyEvent event)?
      onRemoveKeyEvent;
  final VoidCallback onTapCard;
  final VoidCallback onActionTap;
  final VoidCallback? onRemoveTap;

  const _DebrifyAddonCard({
    required this.item,
    required this.isInstalling,
    this.infoFocusNode,
    this.actionFocusNode,
    this.removeFocusNode,
    this.onInfoKeyEvent,
    this.onActionKeyEvent,
    this.onRemoveKeyEvent,
    required this.onTapCard,
    required this.onActionTap,
    this.onRemoveTap,
  });

  @override
  Widget build(BuildContext context) {
    const cyan = kFloxTvAccent;
    const mint = Color(0xFF34D399);
    final mediaTypesText = item.types.isNotEmpty
        ? item.types.join(' • ')
        : item.categoryLabel;
    final badges = item.badges.isNotEmpty
        ? item.badges.take(3).toList()
        : const <String>['STREAMS'];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kFloxGlassSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: item.isInstalled && item.isEnabled
              ? cyan.withValues(alpha: 0.48)
              : cyan.withValues(alpha: 0.20),
          width: 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: FloxTvFocusable(
              focusNode: infoFocusNode,
              onKeyEvent: onInfoKeyEvent,
              borderRadius: BorderRadius.circular(12),
              onTap: onTapCard,
              builder: (_, infoFocused) => AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: infoFocused
                      ? const Color(0x2400D4FF)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: infoFocused ? cyan : Colors.transparent,
                    width: infoFocused ? 2.0 : 1.0,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: ShapeDecoration(
                        color: cyan.withValues(alpha: 0.14),
                        shape: FloxSlantedRoundedBorder(
                          radius: 10,
                          slant: kFloxSlantFactor,
                          side: BorderSide(color: cyan.withValues(alpha: 0.38)),
                        ),
                      ),
                      child: const Icon(
                        Icons.extension_rounded,
                        size: 21,
                        color: cyan,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: FloxTypography.bodyTitleSize,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  item.version.startsWith('v')
                                      ? item.version
                                      : 'v${item.version}',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (item.needsDebrid &&
                                  FloxSettingsStore.activeDebrid != null) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: mint.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    FloxSettingsStore.activeDebrid!.badgeCode,
                                    style: const TextStyle(
                                      color: mint,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                mediaTypesText,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.58),
                                  fontSize: FloxTypography.badgeSize,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              for (final badge in badges)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cyan.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: cyan.withValues(alpha: 0.42),
                                    ),
                                  ),
                                  child: Text(
                                    badge.toUpperCase(),
                                    style: const TextStyle(
                                      color: Color(0xFF7AEBFF),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            item.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: FloxTypography.subtitleSize,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FloxTvFocusable(
                focusNode: actionFocusNode,
                onKeyEvent: onActionKeyEvent,
                borderRadius: BorderRadius.circular(12),
                onTap: onActionTap,
                builder: (_, btnFocused) {
                  if (!item.isInstalled) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 8,
                      ),
                      decoration: ShapeDecoration(
                        color: btnFocused
                            ? kFloxTvFocusFill
                            : mint.withValues(alpha: 0.16),
                        shape: FloxSlantedRoundedBorder(
                          radius: 10,
                          slant: kFloxSlantFactor,
                          side: BorderSide(
                            color: btnFocused ? cyan : mint,
                            width: btnFocused ? 2.0 : 1.0,
                          ),
                        ),
                        shadows: btnFocused ? kFloxTvDoubleRingShadows : null,
                      ),
                      child: isInstalling
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: btnFocused
                                    ? kFloxTvInvertedText
                                    : Colors.white,
                              ),
                            )
                          : Text(
                              'Install',
                              style: TextStyle(
                                color: btnFocused ? kFloxTvInvertedText : mint,
                                fontSize: FloxTypography.subtitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    );
                  }

                  final isOn = item.isEnabled;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: ShapeDecoration(
                      color: btnFocused
                          ? kFloxTvFocusFill
                          : (isOn
                              ? cyan.withValues(alpha: 0.22)
                              : Colors.white.withValues(alpha: 0.08)),
                      shape: FloxSlantedRoundedBorder(
                        radius: 10,
                        slant: kFloxSlantFactor,
                        side: BorderSide(
                          color: btnFocused
                              ? cyan
                              : (isOn
                                  ? cyan.withValues(alpha: 0.85)
                                  : Colors.white24),
                          width: btnFocused ? 2.0 : 1.0,
                        ),
                      ),
                      shadows: btnFocused ? kFloxTvDoubleRingShadows : null,
                    ),
                    child: Text(
                      isOn ? 'Installed • ON' : 'Installed • OFF',
                      style: TextStyle(
                        color: btnFocused
                            ? kFloxTvInvertedText
                            : (isOn ? cyan : Colors.white60),
                        fontSize: FloxTypography.subtitleSize,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  );
                },
              ),
              if (item.isInstalled && onRemoveTap != null) ...[
                const SizedBox(width: 8),
                FloxTvFocusable(
                  focusNode: removeFocusNode,
                  onKeyEvent: onRemoveKeyEvent,
                  borderRadius: BorderRadius.circular(12),
                  onTap: onRemoveTap!,
                  builder: (_, rmFocused) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: ShapeDecoration(
                      color: rmFocused
                          ? kFloxTvFocusFill
                          : const Color(0xFFEF4444).withValues(alpha: 0.14),
                      shape: FloxSlantedRoundedBorder(
                        radius: 10,
                        slant: kFloxSlantFactor,
                        side: BorderSide(
                          color: rmFocused
                              ? cyan
                              : const Color(0xFFEF4444).withValues(alpha: 0.65),
                          width: rmFocused ? 2.0 : 1.0,
                        ),
                      ),
                      shadows: rmFocused ? kFloxTvDoubleRingShadows : null,
                    ),
                    child: Text(
                      'Remove',
                      style: TextStyle(
                        color: rmFocused
                            ? kFloxTvInvertedText
                            : const Color(0xFFFCA5A5),
                        fontSize: FloxTypography.subtitleSize,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

part of '../remote_library_page.dart';

extension _RemoteLibraryViewsPart on _RemoteLibraryPageState {
  Widget _buildSetup(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        Center(
          child: AppSvgIcon(AppIcons.pcLibrary, size: 64, color: cs.primary),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          l10n.remoteLibraryTitle,
          style: tt.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          l10n.remoteLibrarySetupHint,
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.xl),
        TextField(
          controller: _lanController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: l10n.remoteLibraryLanUrlLabel,
            hintText: l10n.remoteLibraryUrlHint,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _remoteController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: l10n.remoteLibraryRemoteUrlLabel,
            hintText: l10n.remoteLibraryRemoteUrlHint,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        LiquidGlassSwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.remoteLibraryAutoSwitch),
          subtitle: Text(l10n.remoteLibraryAutoSwitchDesc),
          value: _autoSwitch,
          onChanged: (value) => _updateState(() => _autoSwitch = value),
        ),
        const SizedBox(height: AppSpacing.sm),
        _buildEndpointStatus(context, l10n),
        const SizedBox(height: AppSpacing.md),
        FilledButton.icon(
          onPressed: _connecting ? null : () => unawaited(_saveAndConnect()),
          icon: _connecting
              ? const SizedBox.square(
                  dimension: AppIconSize.md,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.link_rounded),
          label: Text(l10n.remoteLibraryConnect),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            l10n.remoteLibraryConnectFailed(_error!),
            style: tt.bodyMedium?.copyWith(color: cs.error),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  Widget _buildEndpointStatus(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final switcher = RemoteLibraryEndpoints.switcher;
    if (!switcher.hasAddress) return const SizedBox.shrink();
    final active = switcher.activeUrl;
    final isLan = switcher.mode == EndpointMode.lan;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceBright,
        borderRadius: AppRadius.lgR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLan ? Icons.wifi_rounded : Icons.public_rounded,
                size: AppIconSize.sm,
                color: cs.primary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  _modeLabel(l10n),
                  style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton.icon(
                onPressed: _checkingEndpoint
                    ? null
                    : () => unawaited(_detectEndpoint()),
                icon: _checkingEndpoint
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: AppIconSize.sm),
                label: Text(l10n.remoteLibraryDetectNow),
              ),
            ],
          ),
          if (active.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            _StatusChip(label: active, monospace: true),
          ],
        ],
      ),
    );
  }

  Widget _buildConnected(
    BuildContext context,
    AppLocalizations l10n,
    RemoteLibraryClient client,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 64, color: cs.error),
              const SizedBox(height: AppSpacing.lg),
              Text(
                l10n.remoteLibraryConnectFailed(_error!),
                textAlign: TextAlign.center,
                style: tt.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton.tonal(
                onPressed: () => unawaited(_connect(forceRefresh: true)),
                child: Text(l10n.remoteLibraryRefresh),
              ),
            ],
          ),
        ),
      );
    }
    if (_comics.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildConnectionBanner(context, l10n, client),
              const SizedBox(height: AppSpacing.xl),
              Icon(
                Icons.library_books_outlined,
                size: 64,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                l10n.remoteLibraryEmptyTitle,
                style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                l10n.remoteLibraryEmptySubtitle,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(width);
    final groups = _groupComics(_comics);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, AppSpacing.xs),
            child: _buildConnectionBanner(context, l10n, client),
          ),
        ),
        for (final group in groups) ...[
          if (group.title.isNotEmpty)
            SliverToBoxAdapter(child: _buildGroupHeader(context, l10n, group)),
          if (!_collapsedGroups.contains(group.key))
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, 0),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: ScreenLayout.cardExtent(width),
                  childAspectRatio: 0.55,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _buildComicCard(
                    context,
                    l10n,
                    client,
                    group.items[index],
                  ),
                  childCount: group.items.length,
                ),
              ),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
      ],
    );
  }

  Widget _buildConnectionBanner(
    BuildContext context,
    AppLocalizations l10n,
    RemoteLibraryClient client,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceBright,
        borderRadius: AppRadius.lgR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.9)),
        boxShadow: AppShadows.sm(cs),
      ),
      child: Row(
        children: [
          const _BreathingStatusDot(active: true),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.remoteLibraryTitle,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      _modeLabel(l10n),
                      style: tt.labelSmall?.copyWith(color: cs.primary),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                _StatusChip(
                  label: _activeBase(client),
                  icon: Icons.wifi_rounded,
                  monospace: true,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.remoteLibraryDetectNow,
            onPressed: _connecting || _checkingEndpoint
                ? null
                : () => unawaited(_detectEndpoint()),
            icon: _checkingEndpoint
                ? const SizedBox.square(
                    dimension: AppIconSize.md,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_problem_rounded, size: AppIconSize.lg),
          ),
          IconButton(
            tooltip: l10n.remoteLibraryRefresh,
            onPressed: _connecting
                ? null
                : () => unawaited(_connect(forceRefresh: true)),
            icon: const AppSvgIcon(AppIcons.sync, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupHeader(
    BuildContext context,
    AppLocalizations l10n,
    _RemoteGroup group,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final collapsed = _collapsedGroups.contains(group.key);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _updateState(() {
            if (!_collapsedGroups.add(group.key)) {
              _collapsedGroups.remove(group.key);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: collapsed ? -0.25 : 0,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  child: Icon(
                    Icons.arrow_drop_down,
                    size: 22,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildComicCard(
    BuildContext context,
    AppLocalizations l10n,
    RemoteLibraryClient client,
    RemoteComicEntry entry,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final subtitle = entry.authors.isNotEmpty
        ? entry.authors.join(' / ')
        : l10n.remoteLibraryChapterCount(entry.chapterCount);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => unawaited(_openComic(entry)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _RemoteCover(url: client.coverUrl(entry.pathWord))),
          const SizedBox(height: 6),
          Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (entry.authors.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.xs),
                Text(
                  l10n.remoteLibraryChapterCount(entry.chapterCount),
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  List<_RemoteGroup> _groupComics(List<RemoteComicEntry> comics) {
    final map = <String, _RemoteGroup>{};
    final order = <String>[];
    for (final comic in comics) {
      final key = comic.groupKey;
      var group = map[key];
      if (group == null) {
        group = _RemoteGroup(key: key, title: comic.groupTitle);
        map[key] = group;
        order.add(key);
      }
      group.items.add(comic);
    }
    return [for (final key in order) map[key]!];
  }
}

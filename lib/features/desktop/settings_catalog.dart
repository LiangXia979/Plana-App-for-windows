import '../../l10n/l10n.dart';
import '../profile/widgets/settings_anchor.dart';

/// Public UI labels only. Neither search nor the assistant enumerates stored keys.
enum SettingsArea {
  generation,
  gallerySave,
  appearance,
  shortcuts,
  account,
  network,
  dataImport,
  presets,
  storage,
  stats,
  about;

  String label(AppLocalizations l) => switch (this) {
    generation => l.generationSettings,
    gallerySave => l.profileGallerySave,
    appearance => l.desktopAppearanceAndExperience,
    shortcuts => l.desktopShortcuts,
    account => l.accountAccess,
    network => l.desktopNetworkAndProxy,
    dataImport => l.desktopBackupAndImport,
    presets => l.promptPresets,
    storage => l.storage,
    stats => l.stats,
    about => l.desktopAboutPlana,
  };
}

typedef SettingInfo = ({
  SettingId id,
  SettingsArea area,
  String group,
  String label,
  String aliases,
  List<String> details,
});

List<SettingInfo> settingsCatalog(
  AppLocalizations l, {
  required bool retry,
  required bool jpg,
  required bool blocklist,
  required bool external,
}) {
  final rows = <SettingInfo>[];
  void group(
    SettingsArea area,
    String group,
    List<(SettingId, String, String, List<String>)> items,
  ) {
    for (final (id, title, aliases, details) in items) {
      rows.add((
        id: id,
        area: area,
        group: group,
        label: title,
        aliases: aliases,
        details: details,
      ));
    }
  }

  group(SettingsArea.generation, l.profileGenerationBasics, [
    (SettingId.streamGen, l.streamingGen, '预览 实时', [l.profileStreamHint]),
    (
      SettingId.straightAlpha,
      l.straightAlpha,
      '透明通道 黑边 PNG',
      [l.profileAlphaHint],
    ),
    (
      SettingId.retryOn429,
      l.autoRetry,
      '重试间隔 重试次数 并发 429',
      [l.profileRetryHint],
    ),
    if (retry) (SettingId.retryDelay, l.retryDelay, '间隔', []),
    if (retry) (SettingId.retryCount, l.retryCount, '次数', []),
  ]);
  group(SettingsArea.generation, l.profilePromptRules, [
    (
      SettingId.promptSections,
      l.promptSections,
      '分区开关 主体 正面 负面 合并 单框',
      [l.promptSectionsHint],
    ),
    (
      SettingId.foldLibraryImports,
      l.foldLibraryImports,
      '折叠块 自动折叠 灵感库导入',
      [l.foldLibraryImportsHint],
    ),
    (
      SettingId.foldImageImports,
      l.foldImageImports,
      '读图 折叠块 自动折叠 元数据 空行',
      [l.foldImageImportsHint],
    ),
    (
      SettingId.foldAfterInspirationSave,
      l.foldAfterInspirationSave,
      '存为灵感 自动折叠 折叠块 自动成块',
      [l.foldAfterInspirationSaveHint],
    ),
  ]);
  group(SettingsArea.generation, l.createPageModules, [
    (
      SettingId.modules,
      l.createPageModules,
      '角色 精确参考 图生图 Vibe Transfer 自然语言 风格参考 LoRA 重绘放大 NovelAI NAI Anima Krea 2 排序',
      [],
    ),
  ]);
  group(SettingsArea.gallerySave, l.profileGalleryExport, [
    (
      SettingId.saveFormat,
      l.profileSaveFormat,
      '导出 图片 压缩质量 JPEG WebP',
      [
        l.desktopSavingCopyingAndDraggingImagesToOtherApps,
        l.pngLossless,
        l.jpgLossy,
      ],
    ),
    if (jpg) (SettingId.compressQuality, l.compressQuality, 'JPG JPEG', []),
    (
      SettingId.saveMeta,
      l.profileSaveMetadata,
      '导出元数据策略 保存元数据 图片元数据 图片原数据 保留原始元数据 隐藏 抹除',
      [
        l.profileSaveMetadataHint,
        l.rawMetadata,
        l.clearMeta,
        l.sizeCustom,
        l.customMetadata,
      ],
    ),
    (
      SettingId.trashDays,
      l.trashRetention,
      '回收站保留天数 自动清空',
      [l.trashRetentionHint, l.neverAutoClean],
    ),
  ]);
  group(SettingsArea.gallerySave, l.profileGalleryTemporary, [
    (
      SettingId.collectSaved,
      l.temporaryCollectSaved,
      '导出 自动收集 相册',
      [l.temporaryCollectHint],
    ),
    (
      SettingId.tempNewCanvas,
      l.temporaryNewCanvas,
      '暂存图库',
      [l.temporaryNewCanvasHint],
    ),
    (
      SettingId.tempExitPolicy,
      l.temporaryExitPolicy,
      '暂存图库 保留最新 数量 张数 清空',
      [
        l.temporaryPolicyHint,
        l.temporaryClearAll,
        l.temporaryKeepLatest,
        l.temporaryKeepCount,
      ],
    ),
    (
      SettingId.tempExitAction,
      l.temporaryConfirmExit,
      '暂存 确认 归档 压缩 ZIP',
      [
        l.temporaryConfirmHint,
        l.temporaryAsk,
        l.temporaryDirectClean,
        l.temporaryArchiveThenClean,
      ],
    ),
    (
      SettingId.tempInitHistory,
      l.temporaryHistoryCount,
      '胶片条 张数 初始加载数量 最近',
      [l.temporaryHistoryHint, l.temporaryInitialCountLabel, l.sizeCustom],
    ),
  ]);
  group(SettingsArea.gallerySave, l.profileGalleryLayout, [
    (
      SettingId.galleryGroupLayout,
      l.albumGroupLayout,
      '分组栏 横向滑条 侧边栏 横滑',
      [l.albumGroupLayoutHint, l.categoryHorizontalScroll, l.albumGroupSidebar],
    ),
    (
      SettingId.galleryDragFeel,
      l.galleryDragFeel,
      '拖拽 排序 手感 顺滑 回弹 利落 丝滑 微弹',
      [
        l.galleryDragFeelHint,
        l.galleryDragCrisp,
        l.galleryDragSmooth,
        l.galleryDragBouncy,
      ],
    ),
  ]);
  group(SettingsArea.appearance, l.desktopAppearanceAndExperience, [
    (
      SettingId.language,
      l.creationLanguage,
      '英文 日文 中文 English 日本語',
      [l.followSystem],
    ),
    (
      SettingId.themeMode,
      l.themeMode,
      '主题 明暗 夜间 暗黑 深色 浅色',
      [l.followSystem, l.themeLight, l.themeDark],
    ),
    (SettingId.themeColor, l.themeColor, '强调色 颜色 配色', []),
    (SettingId.textScale, l.globalTextSize, '字号 缩放 文字大小', []),
    (
      SettingId.pageAlign,
      l.pageAlignUi,
      '靠左 宽屏 居中 居左',
      [
        l.desktopSetTheHorizontalAlignmentOfTheProfileContent,
        l.desktopCenter,
        l.desktopLeft,
      ],
    ),
  ]);
  group(SettingsArea.appearance, l.navBarUi, [
    (SettingId.showAssistant, l.showAssistant, '顶栏', [l.hideAiTopHint]),
    (
      SettingId.showTools,
      l.desktopShowToolbox,
      '顶栏',
      [l.desktopShowToolboxInTheTopNavigationOrAccess],
    ),
  ]);
  group(SettingsArea.appearance, l.createPage, [
    (
      SettingId.collapsiblePrompts,
      l.collapsePromptOption,
      '收起 主提示词',
      [l.collapsePromptOptionHint],
    ),
    (
      SettingId.compactSizePresets,
      l.compactSizePresets,
      '分辨率 尺寸 双列',
      [l.compactSizePresetsHint],
    ),
    (
      SettingId.showQuickInspiration,
      l.quickInspirationButton,
      '快捷灵感库',
      [l.quickInspirationButtonHint],
    ),
  ]);
  group(SettingsArea.appearance, l.profileEditorLayout, [
    (
      SettingId.textCategories,
      l.textCategories,
      '文本布局 文本分类 标签分类 分类折叠 分类标题 文本文档 大屏',
      [l.textCategoriesHint],
    ),
    (
      SettingId.blockEditorPlace,
      l.blockEditorPlacement,
      '折叠块 贴边 跟随 固定侧面',
      [l.blockEditorPlacementHint, l.completionFollow, l.completionSide],
    ),
    (
      SettingId.completionPlace,
      l.completionPlacement,
      '主界面 联想 贴边 跟随 固定侧面',
      [l.completionPlacementHint, l.completionFollow, l.completionSide],
    ),
    (
      SettingId.studioCompletionPlace,
      l.studioCompletionPlacement,
      '大屏编辑 补全弹窗 贴边 跟随 固定侧面',
      [l.studioCompletionPlacementHint, l.completionFollow, l.completionSide],
    ),
    (
      SettingId.studioOpenMode,
      l.studioOpenMode,
      '大屏编辑提示词 弹窗 多屏 副屏 F11',
      [l.studioOpenModeHint, l.studioPage, l.studioWindow],
    ),
  ]);
  group(SettingsArea.appearance, l.profileInspirationWorkshop, [
    (
      SettingId.codexHoverPreview,
      l.desktopCodexHoverPreview,
      '法典悬停查看大图',
      [l.desktopCodexImageHoverHint],
    ),
    (
      SettingId.inspirationCatBar,
      l.inspirationCategoryBar,
      '横滑 滚动条',
      [
        l.inspirationCategoryBarHint,
        l.categoryMoreMenu,
        l.categoryHorizontalScroll,
      ],
    ),
    (
      SettingId.inspirationTagMatch,
      l.inspirationTagMatch,
      '灵感多标签 筛选规则',
      [l.inspirationTagMatchHint, l.tagIntersection, l.tagUnion],
    ),
    if (blocklist)
      (
        SettingId.blocklist,
        external ? l.inspirationLibraryBlocklist : l.publicLibraryBlocklist,
        '屏蔽列表 公共库 外部库',
        [l.publicLibraryBlocklistHint, l.inspirationLibraryBlocklistHint],
      ),
    (
      SettingId.workshopAnim,
      l.workshopDrawAnimation,
      '灵感工坊 抽卡',
      [l.workshopDrawAnimationHint],
    ),
  ]);
  return rows;
}

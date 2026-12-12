#!/usr/bin/env bash
# Routine UI validation must not create an NSApplication, windows, or OS input.
set -euo pipefail

if [[ $# -ne 0 ]]; then
    echo "usage: check-ui-library-headless.sh (no desktop options; ONESHOT_TEST_JOBS defaults to 2)" >&2
    exit 2
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"
export CLANG_MODULE_CACHE_PATH="$repo_root/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$repo_root/.build/ModuleCache"
test_jobs="${ONESHOT_TEST_JOBS:-2}"
if [[ ! "$test_jobs" =~ ^[1-9][0-9]*$ ]]; then
    echo "ONESHOT_TEST_JOBS must be a positive integer" >&2
    exit 2
fi

bash scripts/prepare-ui.sh
python3 scripts/checks/test-ui-headless-entrypoints.py
unset ONESHOT_TEST_OFFSCREEN_METAL
echo "Running CPU-only UI checks: no apps, windows, desktop capture, focus changes or OS input."
swift test --package-path Packages/oneshot-ui-swift --scratch-path .build/oneshot-tests --disable-sandbox --manifest-cache local --jobs "$test_jobs" -Xswiftc "-j$test_jobs" --no-parallel
swift test --disable-sandbox --manifest-cache local --jobs "$test_jobs" -Xswiftc "-j$test_jobs" --no-parallel --filter 'GalleryFrameTests|IntrinsicMeasurementsTests|WorkspaceCoordinatorTests|NotebookScrollingTests|UILibraryHostLifecycleTests|ActivityPresentationTests|ActionPresentationTests|ResponseStatusTests|CatalogGeometryBatchTests|CatalogGalleryTests|CatalogHeadlessTests|ToolbarLinksGalleryTests|AdvancedTabsRendererTests|UILibraryAppearanceTests|AsyncOptionsRendererTests|EmojiPickerCatalogTests|FormPortNavigationTests|TypedDatesRendererTests|CalendarConstraintsTests|ZonedDateTimeCatalogTests|DatePortsGalleryTests|GanttRendererTests|DataFlowFixtureTests|DiagramPortsGalleryTests|RowGraphCatalogTests|AnchoredCommentsGalleryTests|LivePresenceFixtureTests|ChatInboxCatalogTests|CollaborationPortsGalleryTests|OnboardingTourGalleryTests|CommandPaletteCatalogTests|UILibraryAsyncAlertDialogTests|OverlayPortsGalleryTests|UILibraryPricingTableTests|UILibraryCheckoutTests|ProfileChecklistGalleryTests|PagePortsGalleryTests|PageToastsTests|PageConfettiRegressionTests|GeographyFixtureTests|AgentRunGalleryTests|MapRunPortsGalleryTests|MapRunCompositeFocusTests|AgentRunCaptionWrapTests|KanbanGalleryTests|SchedulerGalleryTests|OrgChartGalleryTests|LayerThemeResolutionTests|LayoutPortsGalleryTests|MediaImageIOTests|CalendarInputTests|CompactTabHeaderTests|ContentStateComponentTests|TagSelectionComponentTests|AccordionComponentTests|SliderComponentTests|TabStripComponentTests|UIListComponentTests|UIFormComponentTests|EditorChromeTests|UIDialogComponentTests|InputComponentTests|LoadingIndicatorTests|SecretColorFileTests|FormattedInputTests|OneTimeCodeTests|MediaCardsGalleryTests|AvatarUploadGalleryTests|MasonryGalleryFixtureTests|MediaPortsGalleryTests|DataGridGalleryTests|BinaryGalleryTests|BinaryLargeFixtureMapBudgetTests|DataPortsGalleryTests|PageToastActionsTests|AddressGalleryTests|MegaMenuGalleryTests|AICanvasGalleryTests|CompositePortsGalleryTests|CompositePortsHeadlessTests|CodeTabsGalleryTests|InlineDatePickerGalleryTests|TerminalGalleryTests|ModelComparisonGalleryTests|CompactAudioGalleryTests|ShowcasePortsGalleryTests|SplitPanesGalleryTests|VirtualTreeGalleryTests|ComposableAccordionGalleryTests|ContainerPortsGalleryTests|FormSubmissionGalleryTests|UnsavedFormGalleryTests|BasicGridGalleryTests|FormWorkflowsGalleryTests|CollapsibleSidebarGalleryTests|MobileTabBarGalleryTests|ComposableOverlaysGalleryTests|NavigationPartsGalleryTests|RichTextEditorGalleryTests|MentionsGalleryTests|WorkflowMachinesGalleryTests|EditorWorkflowGalleryTests|SettingsPageGalleryTests|ShortcutSheetGalleryTests|SettingsShortcutIntegrationTests|LiveChatGalleryTests|AssistantChatGalleryTests|AgentComposerGalleryTests|VoiceInputGalleryTests|AIComponentsIntegrationTests|LiveChatPresentationTests|TimelineViewsGalleryTests|ModelControlSlidersTests|InferenceOptionsTests|ComposerToolbarTests|RenderTests|MathRenderingTests|MathRegressionTests|AppearanceSDKAdapterTests|GlassThemeTests|LightThemeTests|SourceTextTests|SourcePreviewComponentTests|SelectionAndBrowseTests'

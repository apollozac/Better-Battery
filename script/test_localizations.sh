#!/usr/bin/env bash
# Build-time only. Each language gets a fresh process; this never changes the
# Mac's preferred languages or launches/terminates an installed app.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode-beta.app ]]; then
    export DEVELOPER_DIR="/Applications/Xcode-beta.app/Contents/Developer"
fi
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT_DIR/.build/module-cache}"
export SWIFT_MODULE_CACHE_PATH="${SWIFT_MODULE_CACHE_PATH:-$ROOT_DIR/.build/module-cache}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$ROOT_DIR/.build/cache}"
export BETTER_BATTERY_LOCALIZATION_RESOURCES="$ROOT_DIR/Resources/Localization"
# Never inherit the opt-in interactive Dock animation test for a locale sweep.
export BETTER_BATTERY_TEST_FLIGHT=0

# Compile once, then run the catalog, argument and source-coverage tests.
BETTER_BATTERY_PREVIEW_LANGUAGE=en swift test --disable-sandbox --filter LocalizationTests >&2
build_products="$(swift build --disable-sandbox --show-bin-path)"
if [[ -d "$build_products/BatteryBarTests.xctest" ]]; then
    bundle="$build_products/BatteryBarTests.xctest"
elif [[ -d "$build_products/BetterBatteryPackageTests.xctest" ]]; then
    bundle="$build_products/BetterBatteryPackageTests.xctest"
else
    echo "Localization gate: compiled test bundle not found in $build_products" >&2
    exit 1
fi

checks=(
    SettingsVisualTests/testBuddyFeedbackOffersOnlyAnEmailDraft
    SettingsVisualTests/testBuddyFeedbackShowsAddressIfMailCannotOpen
    SettingsVisualTests/testExperimentalBuddyControlsFollowHostAndDockWithoutStartingEither
    BatteryAppearancePresetTests/testPresetDefinitionsAreCompleteAndIndependent
    SettingsVisualTests/testComparisonRowsApplyCompleteAppearanceAndKeepIndividualChoices
    BatteryContrastTests/testTranslucentOutlineOnlySoftensTheCase
    BatteryAppearancePresetTests/testTranslucentOutlineRoundTripsWithoutChangingExistingLooks
    SettingsVisualTests/testTranslucentOutlineControlFollowsDesignAndContrast
    BatterySetupTests/testSetupLaunchHonorsFirstRunAndExplicitReplay
    BatterySetupTests/testSetupMergesOnlyEditedAlerts
    BatterySetupTests/testSetupPreviewPreservesAdaptiveUntilExplicitSelection
    SettingsVisualTests/testPreviewEditsGeneralWithoutDisablingAdaptiveOrChangingSavedLooks
    SettingsVisualTests/testOneTimeAlertIsSeparateFromRecurringLevels
    AdaptivePaneTests/testPreviewAndDisclosureDoNotApplyRulesOrWritePreferences
    AdaptivePaneTests/testRestoreAfterComparingTemplatesKeepsNewEnablementAndSavedAppearance
    AdaptivePaneTests/testAdaptiveSyncDoesNotEchoEditsOrRestoreStaleRules
    SettingsVisualTests/testWelcomePagesFitAndSaveOnlyOnFinish
    SettingsVisualTests/testSetupCanBeReopenedAndSkippedWithoutApplyingDraft
    LocalizationTests/testActiveConfigurationStringsMatchRequestedCatalog
    BatteryAppearanceTests/testMenuPlacesAppSettingsBeforeBatterySystemSettings
    LocalizationTests/testCatalogsHaveUniqueKeysAndPreserveParagraphsWithoutInvalidCharacters
    LocalizationTests/testEveryParameterizedTranslationFormatsEveryArgument
    LocalizationTests/testPercentageFormattingRespectsLanguageConvention
    LocalizationTests/testFormattingLocaleUsesAppLanguageAndRetainsRegionalPreferences
    BatteryDigitLegibilityTests/testLocalizedPercentPlacementKeepsSteadyWidthAndBatteryAnchor
    BatteryDigitLegibilityTests/testAllTypefacesReserveExactlyThreeDigits
    BatteryDigitLegibilityTests/testLargeDigitsUseTheSameScaleInTheIndicatorAndPreview
    LegibilityProofTests/testHighVisibilityFitsTheCompactWindowAtActualSize
    BatteryAppearancePresetTests/testHighVisibilityOptsIntoAidsWithoutReplacingTypefaceOrMutatingGeneralAppearance
    BatteryAppearancePresetTests/testLooksSavedBeforeDigitStyleStillDecode
    BatteryNewDesignTests/testCompactAndSegmentedLevelsStayDistinct
    SettingsVisualTests/testManualDesignAndDigitMenusUpdateTheLiveLook
    SettingsVisualTests/testAlertOptionsExpandPersistAndFit
    BatteryNotificationSoundTests/testTonePreferencesKeepProminentDefaultAndExplicitSilence
    BatteryNotificationSoundTests/testQuietMixesAreDistinctScaledAndCached
    BatteryAlertRulesTests/testSlowChargeNeedsThirtyMinutesBelowFivePointsAndOnlyFiresOncePerConnection
    BatteryAlertRulesTests/testTimeWarningRequiresDownwardCrossingAndIgnoresEstimateJitter
    BatteryLowBatteryNotificationTests/testTimeWarningAndLivePercentageShareOneSoundAndResetReminder
    BatteryLowBatteryNotificationTests/testAutoClearOnlyRemovesTemporaryAlertsAndProtectsReplacements
    BatteryLowBatteryNotificationTests/testAutoClearHandlesFailedDeliveryEarlyRemovalAndQuit
    BatteryLowBatteryNotificationTests/testTwentyPercentWarningClearsOnlyAfterChargingPastTwentyAndRearms
    OneTimeBatteryAlertTests/testSettingsOfferApplicableLevelsAndExplainUnavailableTargets
    OneTimeBatteryAlertTests/testOneTimeLevelsOnlyOfferFutureTargetsIncludingTrueFull
    OneTimeBatteryAlertTests/testRecurringAndOneTimeShareOneSoundAfterSkippingATarget
    OneTimeBatteryAlertTests/testOneTimeDoesNotBecomePersistentAndCancelsOnSourceChange
    SettingsVisualTests/testNotificationPercentagesFollowLocalizedPlacement
    SettingsVisualTests/testNotificationPermissionBanner
    SettingsVisualTests/testVisibilityControlsAndSavedRow
    SettingsVisualTests/testAdaptiveChoicesAndLiveTimePreview
    AdaptiveConfigurationTests/testStateExamplesAndFormatsMatchTheirPowerSource
    IndicatorFormatTests/testClockUsesLocalizedEndTimeOnlyInMatchingState
    IndicatorFormatTests/testDurationAndCompactTimeUseTheCurrentPowerSource
    SmartIndicatorTests/testMenuLayout
    SmartIndicatorTests/testMenuKeepsSummaryAndOnlyPrimaryCommands
    BatteryBuddyTests/testDockArtworkOnlyChangesWithDisplayedState
    BatteryBuddyTests/testBuddyLocalPanelAndExpressions
    BatteryBuddyTests/testOrbitUpdatesWhileFoldedAndShieldsTheFaceFromText
    SmartIndicatorTests/testMenuUsesOnlyTheNextAlertInTheCurrentDirection
    BatteryUsageJournalTests/testPartialLaunchTracksAwakeDrainWithoutInventingAnUnplug
    BatteryUsageJournalTests/testOvernightSleepIsExcludedFromAwakeDrain
    BatteryUsageJournalTests/testPersistenceIsBoundedAndDoesNotResumeOpenSessions
    BatteryUsageJournalTests/testDenseTimelineCoversAWholeDayAndPreservesLatestLevel
    BatteryUsageJournalTests/testTimelineBreaksAtSleepInvalidSamplesGapsRollbackAndRelaunch
    BatteryUsageJournalTests/testScreenOffDrainRequiresBracketedReadingsAndExcludesSleepAndAdapterTime
    BatteryUsageJournalTests/testHistoryExportsIncludeOnlyRecordedUsageAndAlignedColumns
    BatteryUsageJournalTests/testChargingSessionSeparatesHoldsFromActiveTimeAndReadsRatingOnce
    BatteryUsageJournalTests/testChargingDoesNotCountSleepStaleOrInvalidIntervals
    ChargeTimelineTests/testVoiceOverAndKeyboardCompareRecordedPointsInTimeOrder
    ChargeTimelineTests/testHoverSleepMissingDataAndDragWithoutBridgingGaps
    ChargingHistoryPresentationTests/testRecentAverageUsesOnlyRecordedAwakeTimeBeforeToday
    ChargingHistoryPresentationTests/testPluggedInMenuDistinguishesObservedAndPartialConnections
    BatteryDiagnosticsTests/testCancellingBetweenReadingsSkipsSecondPass
    BatteryDiagnosticsTests/testPowerUsesOnlyValidSystemLoad
    BatteryDiagnosticsTests/testGroupsHelpersBeforeApplyingNoiseFloorAndRanking
    BatteryDiagnosticsTests/testSleepBlockersDistinguishDisplayAndSystemWithoutLeakingAssertionText
    SettingsVisualTests/testHistoryDiagnosticsOnlyRunOnRequestAndResetWhenLeaving
    BatteryHealthJournalTests/testMonthlyCyclesUseOnlyCurrentMonthAndLocalDays
    BatteryHealthPaneTests/testMonthlyCycleRowUsesLocalBaselineAndHidesWhenStale
    SettingsVisualTests/testHistoryWithSessionsAndOvernightDrain
    SmartIndicatorTests/testSavedConfigurationsRoundTrip
    SmartIndicatorTests/testVisibilityAndNativePowerSymbols
    SmartIndicatorTests/testUnplugTimeStartsOnlyAtObservedTransition
    SettingsVisualTests/testCustomAlertRowsStayUniqueAndMatchPresetCheckboxes
    SettingsVisualTests/testAllPanesLayOutAndRender
    SettingsVisualTests/testPresetSamplesAreFixedAndComparisonColumnsAlignWithoutClipping
    SettingsVisualTests/testCompactLiveHeaderAndAllPresetsFitTheInitialViewportWithoutOverlap
    ConfigurationRoutePickerTests/testArrowKeysNavigateAndKeepSelectionSingle
    SettingsVisualTests/testGeneralSetupAndAppFollowBothAppearanceChoices
    SettingsVisualTests/testConfigurationRoutesPreserveAppearance
    SettingsVisualTests/testManualGroupsHaveDistinctSurfacesAndReadableControls
    SettingsVisualTests/testLegibilityAidsSurvivePresetChangesAndActualSizeFits
)
# Enumerate actual catalog folders; LocalizationTests checks that the set
# exactly matches the languages the app declares.
for catalog in "$ROOT_DIR"/Resources/Localization/*.lproj; do
    language="$(basename "$catalog" .lproj)"
    if ! result="$(BETTER_BATTERY_PREVIEW_LANGUAGE="$language" xcrun xctest "$bundle" 2>&1)"; then
        # On runner setup errors xctest may append the process environment.
        # Keep actionable test output, not unrelated credentials.
        printf 'Localization gate failed for %s:\n' "$language" >&2
        sed '/^Displaying process arguments and environment/,$d' <<< "$result" >&2
        exit 1
    fi
    # XCTest can exit 0 if a renamed selector no longer matches. Require all
    # of our named cases to actually pass, not merely "0 failures".
    for test in "${checks[@]}"; do
        if ! grep -Fq "BatteryBarTests.${test%/*} ${test#*/}]' passed" <<< "$result"; then
            printf 'Localization gate: missing passing case %s (%s)\n%s\n' "$test" "$language" "$result" >&2
            exit 1
        fi
    done
    printf 'Localization gate: %s ✓ (full suite; %d required checks)\n' "$language" "${#checks[@]}" >&2
done

<!--
  - SPDX-FileCopyrightText: 2026 Nextcloud contributors
  - SPDX-License-Identifier: AGPL-3.0-or-later
-->

<script setup lang="ts">
import { computed, nextTick, ref, watch } from 'vue'
import { DateTime } from 'luxon'

import { t } from '@nextcloud/l10n'
import { showError } from '@nextcloud/dialogs'

import NcButton from '@nextcloud/vue/components/NcButton'
import NcPopover from '@nextcloud/vue/components/NcPopover'
import NcSelect from '@nextcloud/vue/components/NcSelect'

import CheckIcon from 'vue-material-design-icons/Check.vue'
import CloseIcon from 'vue-material-design-icons/Close.vue'
import CrownIcon from 'vue-material-design-icons/Crown.vue'
import EraserIcon from 'vue-material-design-icons/Eraser.vue'
import MaybeIcon from 'vue-material-design-icons/Tilde.vue'
import SelectionRemoveIcon from 'vue-material-design-icons/SelectionRemove.vue'

import VoteIndicator from './VoteIndicator.vue'
import UserItem from '../User/UserItem.vue'

import { useOptionsStore } from '../../stores/options'
import { usePollStore } from '../../stores/poll'
import { useSessionStore } from '../../stores/session'
import { useVotesStore } from '../../stores/votes'

import type { User } from '../../Types'
import type { Option } from '../../stores/options.types'
import type { Answer } from '../../stores/votes.types'

type GridMode = 'results' | 'edit'

type RichAnswer = {
	name: Answer
	translated: string
}

type GridColumn = {
	key: string
	label: string
	shortLabel: string
	sort: number
}

type GridRow = {
	key: string
	label: string
	sort: number
}

type PointerPosition = {
	x: number
	y: number
}

type GridCellPosition = {
	columnIndex: number
	rowIndex: number
}

const richAnswers: { [key in Answer]: RichAnswer } = {
	yes: { name: 'yes', translated: t('polls', 'Yes') },
	maybe: { name: 'maybe', translated: t('polls', 'Maybe') },
	no: { name: 'no', translated: t('polls', 'No') },
	'': { name: '', translated: t('polls', 'No answer') },
}

const optionsStore = useOptionsStore()
const pollStore = usePollStore()
const sessionStore = useSessionStore()
const votesStore = useVotesStore()

const selectedMode = ref<GridMode>(
	pollStore.permissions.seeResults ? 'results' : 'edit',
)
const selectedOptionIds = ref<Set<number>>(new Set())
const applyingVote = ref(false)
const highlightedUser = ref<User>(sessionStore.currentUser)
const dragStartCell = ref<GridCellPosition | null>(null)
const dragPreviewOptions = ref<Set<number>>(new Set())
const selectionPointerOption = ref<Option | null>(null)
const selectionPointerStartPosition = ref<PointerPosition | null>(null)
const popoverResetKey = ref(0)

const canEditVotes = computed(
	() => pollStore.permissions.vote && !pollStore.status.isExpired,
)

const gridMode = computed<GridMode>(() => {
	if (!pollStore.permissions.seeResults) {
		return 'edit'
	}
	if (!canEditVotes.value) {
		return 'results'
	}
	return selectedMode.value
})

watch(
	() => pollStore.permissions.seeResults,
	(seeResults) => {
		if (!seeResults) {
			selectedMode.value = 'edit'
		}
	},
)

function getOptionDateTime(option: Option): DateTime {
	return option.getDateTime()
}

function getOptionDateLabel(option: Option): string {
	const dateTime = getOptionDateTime(option)
	return dateTime.isValid
		? dateTime.toLocaleString(DateTime.DATE_MED_WITH_WEEKDAY)
		: option.text
}

function getOptionTimeLabel(option: Option): string {
	const dateTime = getOptionDateTime(option)
	if (!dateTime.isValid) {
		return ''
	}

	const duration = option.getDuration()
	if (duration.as('seconds') <= 0) {
		return dateTime.toLocaleString(DateTime.TIME_SIMPLE)
	}

	return `${dateTime.toLocaleString(DateTime.TIME_SIMPLE)} – ${dateTime
		.plus(duration)
		.toLocaleString(DateTime.TIME_SIMPLE)}`
}

function getColumn(option: Option): GridColumn {
	const dateTime = getOptionDateTime(option)
	if (!dateTime.isValid) {
		return {
			key: 'invalid',
			label: t('polls', 'Other options'),
			shortLabel: t('polls', 'Other options'),
			sort: Number.MAX_SAFE_INTEGER,
		}
	}

	return {
		key: dateTime.toISODate() ?? option.text,
		label: dateTime.toLocaleString(DateTime.DATE_MED_WITH_WEEKDAY),
		shortLabel: dateTime.toLocaleString({
			weekday: 'short',
			month: 'short',
			day: 'numeric',
		}),
		sort: dateTime.startOf('day').toMillis(),
	}
}

function getRow(option: Option): GridRow {
	const dateTime = getOptionDateTime(option)
	const duration = option.getDuration()
	if (!dateTime.isValid) {
		return {
			key: `invalid-${option.id}`,
			label: option.text,
			sort: option.order,
		}
	}

	const durationKey = duration.as('seconds')
	const endDateTime = dateTime.plus(duration)
	const durationLabel =
		durationKey > 0
			? ` - ${endDateTime.toLocaleString(DateTime.TIME_SIMPLE)}`
			: ''

	return {
		key: `${dateTime.toFormat('HH:mm:ss')}-${durationKey}`,
		label: `${dateTime.toLocaleString(DateTime.TIME_SIMPLE)}${durationLabel}`,
		sort: dateTime.hour * 3600 + dateTime.minute * 60 + dateTime.second,
	}
}

const grid = computed(() => {
	const columnsByKey = new Map<string, GridColumn>()
	const rowsByKey = new Map<string, GridRow>()
	const optionsByCell = new Map<string, Option[]>()
	const optionCellById = new Map<number, GridCellPosition>()
	const optionsById = new Map<number, Option>()

	optionsStore.orderedOptions.forEach((option) => {
		const column = getColumn(option)
		const row = getRow(option)
		const cellKey = `${row.key}:${column.key}`

		columnsByKey.set(column.key, column)
		rowsByKey.set(row.key, row)
		optionsById.set(option.id, option)
		optionsByCell.set(cellKey, [...(optionsByCell.get(cellKey) ?? []), option])
	})

	const columns = [...columnsByKey.values()].sort((a, b) => a.sort - b.sort)
	const rows = [...rowsByKey.values()].sort((a, b) => a.sort - b.sort)

	rows.forEach((row, rowIndex) => {
		columns.forEach((column, columnIndex) => {
			optionsByCell
				.get(`${row.key}:${column.key}`)
				?.forEach((option) => optionCellById.set(option.id, {
					columnIndex,
					rowIndex,
				}))
		})
	})

	return {
		columns,
		rows,
		optionsByCell,
		optionCellById,
		optionsById,
	}
})

const gridColumnCount = computed(() => grid.value.columns.length)
const selectedOptions = computed(() =>
	optionsStore.orderedOptions.filter((option) =>
		selectedOptionIds.value.has(option.id),
	),
)
const selectedCount = computed(() => selectedOptions.value.length)

const highlightableUsers = computed(() =>
	pollStore.permissions.seeUsernames
		? votesStore.sortedParticipants
		: [sessionStore.currentUser],
)
const highlightedUserIds = computed(
	() => new Set([highlightedUser.value.id]),
)

const bestAvailabilityScore = computed(() =>
	Math.max(
		0,
		...optionsStore.orderedOptions.map((option) => getAvailabilityScore(option)),
	),
)

function getVoteAnswer(option: Option): Answer {
	return votesStore.getVote({
		option,
		user: sessionStore.currentUser,
	}).answer
}

function isVotable(option: Option): boolean {
	return canEditVotes.value && !option.locked && !option.deleted
}

function getVoters(option: Option, answer: Answer): User[] {
	return votesStore.getVotersByOptionAndAnswer({
		optionText: option.text,
		answer,
	})
}

function isHighlightedAnswer(option: Option, answer: Answer): boolean {
	return votesStore.votes.some(
		(vote) =>
			vote.optionId === option.id
			&& vote.answer === answer
			&& highlightedUserIds.value.has(vote.user.id),
	)
}

function getAvailabilityScore(option: Option): number {
	return option.votes.yes + option.votes.maybe * 0.5
}

function getAvailabilityTotal(option: Option): number {
	return option.votes.yes + option.votes.maybe + option.votes.no
}

function getAvailabilityRatio(option: Option): number {
	if (!pollStore.permissions.seeResults) {
		return 0
	}

	const bestScore = bestAvailabilityScore.value
	if (bestScore <= 0) {
		return 0
	}

	return getAvailabilityScore(option) / bestScore
}

function isBestAvailability(option: Option): boolean {
	return getAvailabilityScore(option) > 0
		&& getAvailabilityScore(option) === bestAvailabilityScore.value
}

function getCellStyle(option: Option): Record<string, string> {
	const strength = gridMode.value === 'results' ? getAvailabilityRatio(option) : 0
	return {
		'--availability-strength': strength.toFixed(3),
	}
}

function getCellClass(option: Option): Record<string, boolean> {
	const answer = getVoteAnswer(option)

	return {
		[answer || 'none']: gridMode.value === 'edit',
		'results-mode': gridMode.value === 'results',
		'edit-mode': gridMode.value === 'edit',
		locked: !isVotable(option),
		confirmed: option.confirmed && pollStore.status.isExpired,
		best: isBestAvailability(option),
		selected: selectedOptionIds.value.has(option.id),
		'drag-preview': dragPreviewOptions.value.has(option.id),
		'highlighted-user-yes': isHighlightedAnswer(option, 'yes'),
		'highlighted-user-maybe': isHighlightedAnswer(option, 'maybe'),
		'highlighted-user-no': isHighlightedAnswer(option, 'no'),
	}
}

function updateSelectedOptions(optionIds: Set<number>) {
	selectedOptionIds.value = optionIds
}

async function applyVoteToSelection(answer: Answer) {
	const options = selectedOptions.value.filter((option) => isVotable(option))
	if (!options.length || applyingVote.value) {
		return
	}

	applyingVote.value = true
	clearSelection()
	await nextTick()
	await new Promise<void>((resolve) => {
		requestAnimationFrame(() => resolve())
	})
	try {
		await votesStore.setMany({ options, setTo: answer })
	} catch {
		showError(t('polls', 'Error saving vote'))
	} finally {
		applyingVote.value = false
	}
}

function clearSelection() {
	updateSelectedOptions(new Set())
}

function switchMode(mode: GridMode) {
	selectedMode.value = mode
	clearSelection()
	stopSelection()
}

function getOptionFromPoint(position: PointerPosition): Option | null {
	const element = document
		.elementFromPoint(position.x, position.y)
		?.closest<HTMLElement>('[data-availability-option-id]')

	if (!element?.dataset.availabilityOptionId) {
		return null
	}

	return (
		grid.value.optionsById.get(
			Number.parseInt(element.dataset.availabilityOptionId, 10),
		) ?? null
	)
}

function getOptionRectangle(toOption: Option | null): Set<number> {
	const optionIds = new Set<number>()

	if (!toOption || !dragStartCell.value) {
		return optionIds
	}

	if (!isVotable(toOption)) {
		return optionIds
	}

	const toCell = grid.value.optionCellById.get(toOption.id)
	if (!toCell) {
		return optionIds
	}

	const fromColumn = Math.min(dragStartCell.value.columnIndex, toCell.columnIndex)
	const toColumn = Math.max(dragStartCell.value.columnIndex, toCell.columnIndex)
	const fromRow = Math.min(dragStartCell.value.rowIndex, toCell.rowIndex)
	const toRow = Math.max(dragStartCell.value.rowIndex, toCell.rowIndex)

	for (let rowIndex = fromRow; rowIndex <= toRow; rowIndex += 1) {
		const row = grid.value.rows[rowIndex]
		if (row) {
			for (let columnIndex = fromColumn; columnIndex <= toColumn; columnIndex += 1) {
				const column = grid.value.columns[columnIndex]
				if (column) {
					grid.value.optionsByCell
						.get(`${row.key}:${column.key}`)
						?.forEach((option) => {
							if (isVotable(option)) {
								optionIds.add(option.id)
							}
						})
				}
			}
		}
	}

	return optionIds
}

function previewSelectionRectangle(toOption: Option | null) {
	dragPreviewOptions.value = getOptionRectangle(toOption)
}

function addPreviewToSelection() {
	updateSelectedOptions(new Set([
		...selectedOptionIds.value,
		...dragPreviewOptions.value,
	]))
}

function toggleSelectedOption(option: Option) {
	if (!isVotable(option)) {
		return
	}

	const optionIds = new Set(selectedOptionIds.value)
	if (optionIds.has(option.id)) {
		optionIds.delete(option.id)
	} else {
		optionIds.add(option.id)
	}
	updateSelectedOptions(optionIds)
}

function continueSelection(event: PointerEvent) {
	if (!dragStartCell.value) {
		return
	}

	const option = getOptionFromPoint({
		x: event.clientX,
		y: event.clientY,
	})
	// Keep the last valid endpoint while crossing gaps between slots. This
	// mirrors normal range selection: the range only changes once the pointer
	// reaches another selectable slot.
	if (option) {
		previewSelectionRectangle(option)
	}
}

function startSelection(event: PointerEvent, option: Option) {
	if (gridMode.value !== 'edit' || !isVotable(option)) {
		return
	}

	// NcPopover keeps its open state internally. Remount the popovers when
	// dragging starts so an already open hover popover cannot cover the grid.
	popoverResetKey.value += 1
	const startCell = grid.value.optionCellById.get(option.id)
	selectionPointerOption.value = option
	selectionPointerStartPosition.value = {
		x: event.clientX,
		y: event.clientY,
	}
	dragStartCell.value = startCell ?? null
	dragPreviewOptions.value = new Set([option.id])

	if (event.pointerType !== 'touch') {
		event.preventDefault()
		;(event.currentTarget as HTMLElement).setPointerCapture?.(event.pointerId)
	}
}

function keyboardSelect(option: Option) {
	if (gridMode.value !== 'edit') {
		return
	}
	toggleSelectedOption(option)
}

function stopSelection() {
	dragStartCell.value = null
	dragPreviewOptions.value = new Set()
	selectionPointerOption.value = null
	selectionPointerStartPosition.value = null
}

function finishPointer(event: PointerEvent) {
	if (selectionPointerOption.value && selectionPointerStartPosition.value) {
		const distance = Math.hypot(
			event.clientX - selectionPointerStartPosition.value.x,
			event.clientY - selectionPointerStartPosition.value.y,
		)

		if (distance < 12) {
			toggleSelectedOption(selectionPointerOption.value)
		} else {
			addPreviewToSelection()
		}
	}

	stopSelection()
}
</script>

<template>
	<div class="availability-grid-view" :class="`mode-${gridMode}`">
		<div class="availability-grid__toolbar">
			<div class="availability-grid__mode-toggle">
				<NcButton
					v-if="gridMode === 'results' && canEditVotes"
					:variant="'primary'"
					@click="switchMode('edit')">
					{{ t('polls', 'Vote') }}
				</NcButton>
				<NcButton
					v-else-if="gridMode === 'edit' && pollStore.permissions.seeResults"
					:variant="'primary'"
					@click="switchMode('results')">
					{{ t('polls', 'Done') }}
				</NcButton>
			</div>

			<div
				v-if="gridMode === 'results' && pollStore.permissions.seeResults"
				class="availability-grid__highlight-control">
				<label for="availability-grid-highlight-users">
					{{ t('polls', 'Highlight votes') }}
				</label>
				<NcSelect
					id="availability-grid-highlight-users"
					v-model="highlightedUser"
					:options="highlightableUsers"
					:clearable="false"
					:placeholder="t('polls', 'Select participants')"
					label="displayName" />
			</div>

			<div
				v-if="gridMode === 'edit' && canEditVotes"
				class="availability-grid__selection-tools">
				<span class="availability-grid__selected-count">
					{{ t('polls', 'Selected: {count}', { count: selectedCount }) }}
				</span>
				<NcButton
					:disabled="selectedCount === 0"
					:aria-busy="applyingVote"
					:title="t('polls', 'Set selected to Yes')"
					:aria-label="t('polls', 'Set selected to Yes')"
					:variant="'tertiary'"
					@click="applyVoteToSelection('yes')">
					<template #icon>
						<CheckIcon />
					</template>
					{{ richAnswers.yes.translated }}
				</NcButton>
				<NcButton
					v-if="pollStore.configuration.allowMaybe"
					:disabled="selectedCount === 0"
					:aria-busy="applyingVote"
					:title="t('polls', 'Set selected to Maybe')"
					:aria-label="t('polls', 'Set selected to Maybe')"
					:variant="'tertiary'"
					@click="applyVoteToSelection('maybe')">
					<template #icon>
						<MaybeIcon />
					</template>
					{{ richAnswers.maybe.translated }}
				</NcButton>
				<NcButton
					v-if="pollStore.configuration.useNo"
					:disabled="selectedCount === 0"
					:aria-busy="applyingVote"
					:title="t('polls', 'Set selected to No')"
					:aria-label="t('polls', 'Set selected to No')"
					:variant="'tertiary'"
					@click="applyVoteToSelection('no')">
					<template #icon>
						<CloseIcon />
					</template>
					{{ richAnswers.no.translated }}
				</NcButton>
				<NcButton
					:disabled="selectedCount === 0"
					:aria-busy="applyingVote"
					:title="t('polls', 'Set selected to No answer')"
					:aria-label="t('polls', 'Set selected to No answer')"
					:variant="'tertiary'"
					@click="applyVoteToSelection('')">
					<template #icon>
						<EraserIcon />
					</template>
					{{ richAnswers[''].translated }}
				</NcButton>
				<NcButton
					:disabled="selectedCount === 0"
					:title="t('polls', 'Clear selection')"
					:aria-label="t('polls', 'Clear selection')"
					:variant="'tertiary-no-background'"
					@click="clearSelection()">
					<template #icon>
						<SelectionRemoveIcon />
					</template>
				</NcButton>
			</div>
		</div>

		<div class="availability-grid__scroll">
			<div class="availability-grid" role="table">
				<div class="availability-grid__corner" role="columnheader" />
				<div
					v-for="column in grid.columns"
					:key="column.key"
					class="availability-grid__date"
					role="columnheader"
					:title="column.label">
					{{ column.shortLabel }}
				</div>

				<template v-for="row in grid.rows" :key="row.key">
					<div class="availability-grid__time" role="rowheader">
						{{ row.label }}
					</div>

					<div
						v-for="column in grid.columns"
						:key="`${row.key}-${column.key}`"
						class="availability-grid__cell"
						role="cell">
							<NcPopover
								v-for="option in grid.optionsByCell.get(`${row.key}:${column.key}`)
									?? []"
								:key="`${option.id}-${popoverResetKey}`"
							:triggers="dragStartCell ? [] : ['hover', 'focus']"
							no-focus-trap
							close-on-click-outside>
							<template #trigger>
								<button
									class="availability-grid__button"
									:class="getCellClass(option)"
									:style="getCellStyle(option)"
									:data-availability-option-id="option.id"
									:aria-disabled="gridMode !== 'edit' || !isVotable(option)"
									:aria-pressed="gridMode === 'edit' ? selectedOptionIds.has(option.id) : undefined"
									:aria-label="
										t('polls', 'Select option {option}', {
											option: option.text,
										})
									"
									:title="option.text"
									@pointerdown="startSelection($event, option)"
									@pointermove="continueSelection($event)"
									@pointerup="finishPointer"
									@pointercancel="stopSelection"
									@keydown.enter.prevent="keyboardSelect(option)"
									@keydown.space.prevent="keyboardSelect(option)">
					<VoteIndicator
						v-if="gridMode === 'edit'"
						:answer="getVoteAnswer(option)" />
									<span
										v-if="gridMode === 'results' && pollStore.permissions.seeResults"
										class="availability-grid__score">
										{{ option.votes.yes }}
										<span v-if="pollStore.configuration.allowMaybe">
											/ {{ option.votes.maybe }}
										</span>
									</span>
									<span
										v-if="gridMode === 'results' && pollStore.permissions.seeResults"
										class="availability-grid__total">
										<CrownIcon
											v-if="isBestAvailability(option)"
											:size="15"
											class="availability-grid__crown-icon"
											fill-color="#d6a128"
											:title="t('polls', 'Best availability')" />
										{{ getAvailabilityTotal(option) }}
									</span>
									<span
										v-if="gridMode === 'edit' && isBestAvailability(option)"
										class="availability-grid__crown availability-grid__crown--edit"
										:title="t('polls', 'Best availability')"
										aria-hidden="true">
										<CrownIcon
											:size="15"
											class="availability-grid__crown-icon"
											fill-color="#d6a128" />
									</span>
								</button>
							</template>

							<div class="availability-grid__popover">
								<div class="availability-grid__popover-header">
									<strong>{{ getOptionDateLabel(option) }}</strong>
									<span v-if="getOptionTimeLabel(option)">
										{{ getOptionTimeLabel(option) }}
									</span>
								</div>
								<template v-if="pollStore.permissions.seeResults">
									<div class="availability-grid__voters">
										<div class="availability-grid__voters-header">
											<strong>{{ richAnswers.yes.translated }}</strong>
											<span>{{ getVoters(option, 'yes').length }}</span>
										</div>
										<div v-if="getVoters(option, 'yes').length" class="availability-grid__voter-list">
											<UserItem
												v-for="voter in getVoters(option, 'yes')"
												:key="voter.id"
												:user="voter" />
										</div>
										<span v-else>{{ t('polls', 'No voters') }}</span>
									</div>

									<div
										v-if="pollStore.configuration.allowMaybe"
										class="availability-grid__voters">
										<div class="availability-grid__voters-header">
											<strong>{{ richAnswers.maybe.translated }}</strong>
											<span>{{ getVoters(option, 'maybe').length }}</span>
										</div>
										<div v-if="getVoters(option, 'maybe').length" class="availability-grid__voter-list">
											<UserItem
												v-for="voter in getVoters(option, 'maybe')"
												:key="voter.id"
												:user="voter" />
										</div>
										<span v-else>{{ t('polls', 'No voters') }}</span>
									</div>
								</template>
							</div>
						</NcPopover>
					</div>
				</template>
			</div>
		</div>
	</div>
</template>

<style lang="scss" scoped>
.availability-grid-view {
	--availability-cell-size: 46px;
	--availability-column-min: 6.5rem;
	--availability-column-max: 11.5rem;
	--availability-time-column: 9.5rem;
	width: 100%;
	max-width: 100%;
}

.availability-grid__scroll {
	overflow-x: auto;
	width: 100%;
	max-width: 100%;
	padding-block: 8px 12px;
	overscroll-behavior-x: contain;
	scrollbar-color: var(--color-primary-element) var(--color-background-hover);
	scrollbar-gutter: stable;
	scrollbar-width: thin;
	touch-action: pan-x pan-y;
	background:
		linear-gradient(to right, var(--color-main-background) 30%, transparent) 0 0 / 32px 100% local,
		linear-gradient(to left, var(--color-main-background) 30%, transparent) 100% 0 / 32px 100% local,
		linear-gradient(to right, rgb(0 0 0 / 0.35), transparent) 0 0 / 14px 100% scroll,
		linear-gradient(to left, rgb(0 0 0 / 0.35), transparent) 100% 0 / 14px 100% scroll;
	background-repeat: no-repeat;
}

.availability-grid__scroll::-webkit-scrollbar {
	height: 10px;
}

.availability-grid__scroll::-webkit-scrollbar-track {
	background: var(--color-background-hover);
	border-radius: var(--border-radius);
}

.availability-grid__scroll::-webkit-scrollbar-thumb {
	background: var(--color-primary-element);
	border-radius: var(--border-radius);
}

.availability-grid__toolbar {
	display: flex;
	flex-wrap: wrap;
	gap: 8px 16px;
	align-items: center;
	padding-inline: 8px;
	margin-block-end: 6px;
}

.availability-grid__highlight-control {
	display: flex;
	align-items: center;
	gap: 8px;
	min-width: min(280px, 100%);

	label {
		color: var(--color-text-maxcontrast);
		font-size: 0.85rem;
		white-space: nowrap;
	}

	:deep(.vs__dropdown-toggle) {
		min-height: 34px;
	}
}

.availability-grid__mode-toggle,
.availability-grid__selection-tools {
	display: flex;
	flex-wrap: wrap;
	gap: 8px;
	align-items: center;
}

.availability-grid__selected-count {
	min-width: max-content;
	font-weight: 600;
	color: var(--color-text-maxcontrast);
}

.availability-grid {
	display: grid;
	grid-template-columns: var(--availability-time-column) repeat(
			v-bind('gridColumnCount'),
			minmax(var(--availability-column-min), var(--availability-column-max))
		);
	gap: 1px;
	width: max-content;
	max-width: none;
	background: var(--color-border);
	border: 1px solid var(--color-border);
	border-radius: var(--border-radius-container);
	overflow: clip;
}

.availability-grid__corner,
.availability-grid__date,
.availability-grid__time,
.availability-grid__cell {
	background: var(--color-main-background);
}

.availability-grid__corner,
.availability-grid__date,
.availability-grid__time {
	position: sticky;
	z-index: 2;
	font-weight: 600;
}

.availability-grid__corner,
.availability-grid__time {
	inset-inline-start: 0;
}

.availability-grid__date {
	top: 0;
	min-height: 42px;
	padding: 6px;
	text-align: center;
	align-content: center;
	line-height: 1.25;
}

.availability-grid__time {
	min-height: var(--availability-cell-size);
	padding-inline: 10px;
	align-content: center;
	white-space: nowrap;
	font-size: 0.9rem;
}

.availability-grid__corner {
	z-index: 3;
	top: 0;
}

.availability-grid__cell {
	min-height: var(--availability-cell-size);
	padding: 2px;
	display: grid;
	gap: 2px;
}

.availability-grid__button {
	--availability-mix: calc(var(--availability-strength) * 100%);
	display: grid;
	grid-template-columns: 1fr auto;
	align-items: center;
	justify-items: center;
	gap: 4px;
	min-height: 38px;
	width: 100%;
	border: 1px solid transparent;
	border-radius: var(--border-radius);
	background: var(--color-background-hover);
	color: var(--color-main-text);
	cursor: pointer;
	touch-action: pan-x pan-y;
	user-select: none;
	position: relative;

	&.edit-mode.yes {
		background: var(--color-polls-background-yes);
		border-color: var(--color-border-success);
	}

	&.edit-mode.maybe {
		background: var(--color-polls-background-maybe);
		border-color: var(--color-warning);
	}

	&.edit-mode.no {
		background: var(--color-polls-background-no);
		border-color: var(--color-error);
	}

	&.results-mode {
		background:
			linear-gradient(
				90deg,
				rgba(41, 171, 68, calc(0.14 + var(--availability-strength) * 0.42)),
				rgba(41, 171, 68, calc(0.08 + var(--availability-strength) * 0.24))
			),
			var(--color-background-hover);
		border-color: rgba(41, 171, 68, calc(0.25 + var(--availability-strength) * 0.45));
		cursor: default;
	}

	&.results-mode.best {
		background:
			linear-gradient(90deg, rgba(67, 210, 92, 0.7), rgba(67, 210, 92, 0.36)),
			var(--color-background-hover);
		border-color: var(--color-border-success);
		box-shadow: inset 0 0 0 1px var(--color-border-success);
	}

	&.results-mode.highlighted-user-yes {
		outline: 2px solid var(--color-polls-foreground-yes);
		outline-offset: -3px;
	}

	&.results-mode.highlighted-user-maybe {
		outline: 2px solid var(--color-polls-foreground-maybe);
		outline-offset: -3px;
	}

	&.results-mode.highlighted-user-no {
		outline: 2px solid var(--color-polls-foreground-no);
		outline-offset: -3px;
	}

	&.locked {
		cursor: default;
		opacity: 0.7;
	}

	&.confirmed {
		box-shadow: inset 0 0 0 2px var(--color-border-success);
	}

	&.selected {
		border-color: var(--color-primary-element);
		box-shadow:
			inset 0 0 0 2px var(--color-primary-element),
			0 0 0 1px var(--color-primary-element);
	}

	&.drag-preview {
		background-image: linear-gradient(
			color-mix(in srgb, var(--color-primary-element) 32%, transparent),
			color-mix(in srgb, var(--color-primary-element) 32%, transparent)
		);
		box-shadow:
			inset 0 0 0 2px var(--color-primary-element),
			0 0 0 1px var(--color-primary-element);
	}

	&:not(.locked):hover,
	&:focus-visible {
		border-color: var(--color-primary-element);
	}
}

.availability-grid__button :deep(.vote-indicator) {
	min-width: 24px;
	min-height: 24px;
}

.availability-grid__button :deep(.vote-indicator .material-design-icon) {
	width: 24px;
	height: 24px;
}

.availability-grid__score {
	font-weight: 700;
	white-space: nowrap;
}

.availability-grid__total {
	display: inline-flex;
	align-items: center;
	gap: 2px;
	font-size: 0.72rem;
	font-weight: 700;
	color: var(--color-text-maxcontrast);

	:deep(.material-design-icon) {
		filter: drop-shadow(0 1px 1px rgb(0 0 0 / 0.95));
	}
}

.availability-grid__crown {
	display: flex;
	line-height: 1;
	pointer-events: none;
}

.availability-grid__crown-icon {
	filter: drop-shadow(0 1px 1px rgb(0 0 0 / 0.95));
}

.availability-grid__crown--edit {
	position: absolute;
	top: 50%;
	inset-inline-end: 6px;
	transform: translateY(-50%);
}

.availability-grid__popover {
	display: grid;
	gap: 12px;
	min-width: min(280px, 76vw);
	max-width: min(340px, 82vw);
	padding: 14px;
	color: var(--color-main-text);
}

.availability-grid__popover-header {
	display: grid;
	gap: 3px;
	padding-block-end: 10px;
	border-block-end: 1px solid var(--color-border);

	strong {
		font-size: 1rem;
	}

	span {
		color: var(--color-text-maxcontrast);
		font-size: 0.85rem;
	}
}

.availability-grid__voters {
	display: grid;
	gap: 6px;
}

.availability-grid__voters-header {
	display: flex;
	align-items: center;
	justify-content: space-between;
	color: var(--color-text-maxcontrast);
	font-size: 0.85rem;

	span {
		min-width: 1.4rem;
		padding: 1px 5px;
		border-radius: 999px;
		background: var(--color-background-hover);
		text-align: center;
		font-size: 0.75rem;
	}
}

.availability-grid__voter-list {
	display: grid;
	gap: 2px;
	max-height: 220px;
	overflow-y: auto;

	:deep(.user-item) {
		margin: 0;
		padding: 4px 6px;
		border-radius: var(--border-radius-small);

		&:hover {
			background: var(--color-background-hover);
		}
	}
}

@media only screen and (min-width: 1200px) {
	.availability-grid-view {
		--availability-cell-size: 42px;
		--availability-column-min: 5.8rem;
		--availability-column-max: 10.75rem;
	}
}

@media only screen and (max-width: 640px) {
	.availability-grid-view {
		--availability-cell-size: 42px;
		--availability-column-min: 5.4rem;
		--availability-column-max: 5.4rem;
		--availability-time-column: 8.75rem;
	}

	.availability-grid__date,
	.availability-grid__time {
		font-size: 0.78rem;
	}

	.availability-grid__toolbar {
		align-items: stretch;
	}

	.availability-grid__mode-toggle,
	.availability-grid__selection-tools {
		width: 100%;
	}

	.availability-grid__cell {
		padding: 2px;
	}

	.availability-grid__button {
		min-height: 34px;
		grid-template-columns: 1fr;
	}

	.availability-grid__total {
		display: none;
	}
}
</style>

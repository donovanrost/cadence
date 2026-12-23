/** Public API of the changes feature. */
export { default as ConfigStatus } from "./ConfigStatus.vue";
export { default as StagedBar } from "./StagedBar.vue";
export { default as FailureOutcomeCallout } from "./FailureOutcomeCallout.vue";
export { useStageFailure } from "./useStageFailure.ts";
export { default as StagedArchive } from "./StagedArchive.vue";
export { type RefusalOutcome } from "./refusals.ts";
export { setRoomSentence } from "./bounds.ts";
export {
  errorCode,
  failureOutcome,
  type FailureOutcome,
  invalidOpDetails,
  type PreviewItem,
  previewReader,
  type Preview,
} from "./actions.ts";
export { previewOps, stageChange, type StageOp } from "./api/index.ts";
export { itemLine } from "./itemLines.ts";
export { fieldErrors } from "./fieldErrors.ts";
export { kindLabel } from "./shapes.ts";
export { tableActor, who, type TableActor } from "./revision-record.ts";
export { checkKeyText, checkLabel, type FieldErrorCode, type HoldReason } from "./preview.ts";
export { refreshConfigState, useCanStage, useConfigState } from "./useConfigState.ts";
export { default as SchemaForm } from "./SchemaForm.vue";
export { default as KindEditor } from "./KindEditor.vue";
export type { Change, FormRules, FormState } from "./formRules.ts";
export {
  diffEdits,
  displayValue,
  fromDocument,
  toValue,
  visible,
  type SchemaField,
  type FormValues,
} from "./kindSchema.ts";
export {
  fetchKindSchema,
  kindSchemaReader,
  schemaFieldReader,
  type KindSchema,
} from "./api/index.ts";
export type { ChangeSet, RevisionDetail } from "./shapes.ts";
export { fetchEntityRevisionsPage } from "./api/index.ts";
export { default as FieldRows } from "./FieldRows.vue";
/** U89 record lines with the ADMIN MODE tag (P3 #227), shared with activations. */
export { default as RecordLine } from "./RecordLine.vue";
export type { HeaderPart } from "./revision-record.ts";

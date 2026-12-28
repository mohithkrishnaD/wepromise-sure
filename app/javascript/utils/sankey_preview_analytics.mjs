export const SANKEY_PREVIEW_VERSION = "cash_flow_v1";

// PostHog analytics/feedback are disabled in this air-gapped local build.
export function capturePreviewEvent() {
  return false;
}

export function sankeyFeedbackSurvey() {
  return null;
}

export function sankeyFeedbackResponse() {
  return {};
}

export function feedbackClient() {
  return undefined;
}

export function selfHostedFeedbackOptions() {
  return {};
}

export function sanitizeSelfHostedFeedback() {
  return null;
}

export function initializeSelfHostedFeedback() {
  // No-op: external PostHog SDK loading is disabled.
}

export function captureSankeyComparison() {
  return false;
}

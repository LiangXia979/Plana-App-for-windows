/// Public host shared with the Windows owner's tool at build time. Do not
/// source this from writable preferences, messages, or a server redirect.
const diagnosticHost = 'telemetry.liangxia.dpdns.org';
const diagnosticOrigin = 'https://$diagnosticHost';
const telemetryUrl = '$diagnosticOrigin/v1/telemetry';
const feedbackUrl = '$diagnosticOrigin/v1/feedback';
const healthUrl = '$diagnosticOrigin/health';

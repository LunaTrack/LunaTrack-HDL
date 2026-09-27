export type CameraStreamId = 0 | 1 | 2;

export type CaptureCommand =
  | "HELLO"
  | "STATUS"
  | "CONFIGURE_CAPTURE"
  | "START_CAPTURE"
  | "STOP_CAPTURE"
  | "RESTART_CAPTURE";

export interface ControlRequest {
  transactionId: number;
  command: CaptureCommand;
  attempt: number;
  payload: Uint8Array;
}

export interface StreamDiagnostics {
  captureEpoch: number;
  sequence: readonly [number, number, number];
  recordsAccepted: readonly [number, number, number];
  crcFailures: number;
  continuityFaults: number;
  restartRequests: number;
}

// The Tauri backend owns socket I/O and decoder state. The UI receives only
// validated state snapshots and sends typed control requests.

pub const RECORD_BYTES: usize = 1420;
pub const HEADER_BYTES: usize = 20;
pub const CHUNK_BYTES: usize = 1400;
pub const RECORD_MAGIC: u16 = 0xc532;
pub const VERSION: u8 = 1;
pub const PC_CONTROL_MAGIC: u16 = 0xc543;
pub const RESTART_CAPTURE: u8 = 0x06;
pub const FRAME_FLAG_CAPTURE_START: u8 = 0x02;

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum StreamFault {
    InvalidRecord,
    EpochChangedWithoutStart {
        stream: u8,
        epoch: u16,
    },
    Sequence {
        stream: u8,
        expected: u32,
        received: u32,
    },
}

#[derive(Default)]
pub struct StreamContinuity {
    epochs: [Option<u16>; 3],
    next_sequences: [Option<u32>; 3],
}

pub fn crc16_ccitt_false(bytes: &[u8]) -> u16 {
    let mut crc = 0xffffu16;
    for byte in bytes {
        crc ^= (*byte as u16) << 8;
        for _ in 0..8 {
            crc = (crc << 1) ^ if crc & 0x8000 != 0 { 0x1021 } else { 0 };
        }
    }
    crc
}

pub fn crc32_ieee(bytes: &[u8]) -> u32 {
    let mut crc = 0xffff_ffffu32;
    for byte in bytes {
        crc ^= *byte as u32;
        for _ in 0..8 {
            crc = (crc >> 1) ^ if crc & 1 != 0 { 0xedb8_8320 } else { 0 };
        }
    }
    crc ^ 0xffff_ffff
}

pub fn cobs_encode(input: &[u8]) -> Vec<u8> {
    let mut output = vec![0];
    let mut code_index = 0;
    let mut code = 1u8;
    for byte in input {
        if *byte == 0 {
            output[code_index] = code;
            code_index = output.len();
            output.push(0);
            code = 1;
        } else {
            output.push(*byte);
            code = code.wrapping_add(1);
            if code == 0xff {
                output[code_index] = code;
                code_index = output.len();
                output.push(0);
                code = 1;
            }
        }
    }
    output[code_index] = code;
    output
}

pub fn cobs_decode(input: &[u8]) -> Option<Vec<u8>> {
    let mut output = Vec::with_capacity(input.len());
    let mut read = 0usize;
    while read < input.len() {
        let code = *input.get(read)?;
        read += 1;
        if code == 0 || read + code as usize - 1 > input.len() {
            return None;
        }
        for _ in 1..code {
            output.push(*input.get(read)?);
            read += 1;
        }
        if code != 0xff && read < input.len() {
            output.push(0);
        }
    }
    Some(output)
}

pub fn validate_record(record: &[u8]) -> bool {
    if record.len() != RECORD_BYTES
        || u16::from_le_bytes([record[0], record[1]]) != RECORD_MAGIC
        || record[2] != VERSION
        || record[3] > 2
        || u16::from_le_bytes([record[12], record[13]]) as usize != CHUNK_BYTES
        || record[15] & !0x03 != 0
    {
        return false;
    }
    let expected = u32::from_le_bytes(record[16..20].try_into().unwrap());
    let mut input = Vec::with_capacity(16 + CHUNK_BYTES);
    input.extend_from_slice(&record[..16]);
    input.extend_from_slice(&record[20..]);
    crc32_ieee(&input) == expected
}

pub fn validate_pc_control(datagram: &[u8]) -> bool {
    if datagram.len() < 14
        || u16::from_le_bytes([datagram[0], datagram[1]]) != PC_CONTROL_MAGIC
        || datagram[2] != VERSION
        || datagram[4] & !0x03 != 0
    {
        return false;
    }
    let payload_bytes = u16::from_le_bytes([datagram[10], datagram[11]]) as usize;
    if payload_bytes > 48 || datagram.len() != 14 + payload_bytes {
        return false;
    }
    let offset = datagram.len() - 2;
    crc16_ccitt_false(&datagram[..offset])
        == u16::from_le_bytes([datagram[offset], datagram[offset + 1]])
}

impl StreamContinuity {
    /// Accepts exactly in-order records for each stream and identifies the
    /// condition which requires the caller to send RESTART_CAPTURE.
    pub fn observe(&mut self, record: &[u8]) -> Result<(), StreamFault> {
        if !validate_record(record) {
            return Err(StreamFault::InvalidRecord);
        }
        let stream = record[3];
        let stream_index = stream as usize;
        let epoch = u16::from_le_bytes([record[4], record[5]]);
        let sequence = u32::from_le_bytes(record[8..12].try_into().unwrap());
        let capture_start = record[15] & FRAME_FLAG_CAPTURE_START != 0;

        if self.epochs[stream_index] != Some(epoch) {
            if !capture_start {
                return Err(StreamFault::EpochChangedWithoutStart { stream, epoch });
            }
            self.epochs[stream_index] = Some(epoch);
            self.next_sequences[stream_index] = None;
        }
        if let Some(expected) = self.next_sequences[stream_index] {
            if sequence != expected {
                return Err(StreamFault::Sequence {
                    stream,
                    expected,
                    received: sequence,
                });
            }
        }
        self.next_sequences[stream_index] = Some(sequence.wrapping_add(1));
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn canonical_crc_vectors_pass() {
        assert_eq!(crc32_ieee(b"123456789"), 0xcbf4_3926);
        assert_eq!(crc16_ccitt_false(b"123456789"), 0x29b1);
    }

    #[test]
    fn canonical_record_passes_and_corruption_fails() {
        let mut record = vec![0u8; RECORD_BYTES];
        record[0..2].copy_from_slice(&RECORD_MAGIC.to_le_bytes());
        record[2] = VERSION;
        record[3] = 2;
        record[4..6].copy_from_slice(&0x1234u16.to_le_bytes());
        record[8..12].copy_from_slice(&0x89ab_cdefu32.to_le_bytes());
        record[12..14].copy_from_slice(&(CHUNK_BYTES as u16).to_le_bytes());
        record[14] = 4;
        record[15] = 3;
        for (index, byte) in record[20..].iter_mut().enumerate() {
            *byte = index as u8;
        }
        let mut input = record[..16].to_vec();
        input.extend_from_slice(&record[20..]);
        record[16..20].copy_from_slice(&crc32_ieee(&input).to_le_bytes());
        assert!(validate_record(&record));
        record[140] ^= 1;
        assert!(!validate_record(&record));
    }

    #[test]
    fn canonical_restart_datagram_passes() {
        let datagram = [
            0x43,
            0xc5,
            1,
            RESTART_CAPTURE,
            0,
            1,
            0x40,
            0x30,
            0x20,
            0x10,
            2,
            0,
            0xaa,
            0x55,
            0xe8,
            0x32,
        ];
        assert!(validate_pc_control(&datagram));
    }

    #[test]
    fn canonical_uart_cobs_vector_round_trips() {
        let encoded = [
            0x06, 0x01, 0x06, 0x34, 0x12, 0x02, 0x05, 0xaa, 0x55, 0xb1, 0xab,
        ];
        let decoded = [0x01, 0x06, 0x34, 0x12, 0x02, 0, 0xaa, 0x55, 0xb1, 0xab];
        assert_eq!(cobs_decode(&encoded), Some(decoded.to_vec()));
        assert_eq!(cobs_encode(&decoded), encoded);
    }

    #[test]
    fn continuity_requires_a_new_epoch_start_and_ordered_sequence() {
        let mut record = vec![0u8; RECORD_BYTES];
        record[0..2].copy_from_slice(&RECORD_MAGIC.to_le_bytes());
        record[2] = VERSION;
        record[3] = 1;
        record[4..6].copy_from_slice(&7u16.to_le_bytes());
        record[12..14].copy_from_slice(&(CHUNK_BYTES as u16).to_le_bytes());
        record[15] = FRAME_FLAG_CAPTURE_START;
        let mut crc_input = record[..16].to_vec();
        crc_input.extend_from_slice(&record[20..]);
        record[16..20].copy_from_slice(&crc32_ieee(&crc_input).to_le_bytes());
        let mut continuity = StreamContinuity::default();
        assert_eq!(continuity.observe(&record), Ok(()));

        record[8..12].copy_from_slice(&2u32.to_le_bytes());
        let mut crc_input = record[..16].to_vec();
        crc_input.extend_from_slice(&record[20..]);
        record[16..20].copy_from_slice(&crc32_ieee(&crc_input).to_le_bytes());
        assert_eq!(
            continuity.observe(&record),
            Err(StreamFault::Sequence {
                stream: 1,
                expected: 1,
                received: 2
            })
        );
    }
}

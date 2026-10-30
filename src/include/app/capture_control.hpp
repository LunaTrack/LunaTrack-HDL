#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "camera/camera_service.hpp"
#include "camera/capture_config.hpp"
#include "clock/xclk_controller.hpp"
#include "led/ir_led.hpp"
#include "log/log_ring.hpp"
#include "transport/control_handler.hpp"

namespace ft::app {

// The application side of the UART control link: HELLO identity, the capture
// parameters of CONFIGURE_CAPTURE (protocol/v2/CONFIG_PARAMS.md), the log level,
// and the BOOTED, CAMERA_FAULT and LOG frames. It owns the configuration in
// effect; the C5 owns the saved one and sends it after every boot.
class CaptureControl final : public transport::ControlHandler {
public:
    CaptureControl(camera::CameraService& cameras, clock::XclkController& xclk, led::IrLed& leds)
        : cameras(cameras), xclk(xclk), leds(leds) {}

    // Records the boot identity and the configuration the cameras were brought up with.
    void initialize(std::uint32_t boot_id, std::uint8_t reset_cause, const camera::CaptureConfig& config);

    // Applies the IR LED policy for the current capture state; call every loop pass.
    void update_leds(transport::CaptureState state);

    // Encodes the UART LOG payload of a line: level, lines dropped before it,
    // timestamp, text. Returns its length; payload holds CONTROL_MAX_PAYLOAD bytes.
    static std::uint16_t encode_log(const log::LogLine& line, std::uint8_t* payload);

    // transport::ControlHandler
    void                                                        identity(transport::ControlIdentity& identity) override;
    std::array<std::uint8_t, transport::TRANSPORT_STREAM_COUNT> camera_status() override;
    std::uint32_t                                               log_lines_dropped() override;
    transport::ConfigureProgress                                configure(const std::uint8_t*      payload,
                                                                          std::size_t              payload_bytes,
                                                                          transport::CaptureState  state,
                                                                          transport::ControlReply& reply) override;
    transport::ConfigureProgress                                poll_configure(transport::ControlReply& reply) override;
    bool                                                        set_log_level(std::uint8_t level, bool uart0_mirror) override;
    bool next_unsolicited(transport::ControlType& type, std::uint8_t* payload, std::uint16_t& payload_bytes) override;

private:
    // One decoded configure entry.
    struct Entry {
        std::uint8_t param = 0U;
        std::uint8_t target = 0U;
        std::int32_t value = 0;
    };

    static constexpr std::size_t ENTRY_MAX = 39U;

    bool                         parse(const std::uint8_t* payload, std::size_t payload_bytes, transport::ControlReply& reply);
    void                         answer_get(transport::ControlReply& reply);
    transport::ConfigureProgress apply_set(transport::CaptureState state, bool reset, transport::ControlReply& reply);
    bool                         read_value(const Entry& entry, std::int32_t& value);
    bool                         camera_usable(std::size_t camera_index) const;
    void                         finish_reply(transport::ControlReply& reply);
    void                         apply_leds();

    camera::CameraService& cameras;
    clock::XclkController& xclk;
    led::IrLed&            leds;

    camera::CaptureConfig config {};
    std::uint32_t         boot_id = 0U;
    std::uint8_t          reset_cause = 0U;
    bool                  booted_reported = false;
    bool                  leds_on = false;

    // The request being answered: its op and entries.
    std::uint8_t                 request_op = 0U;
    std::array<Entry, ENTRY_MAX> entries {};
    std::size_t                  entry_count = 0U;
};

} // namespace ft::app

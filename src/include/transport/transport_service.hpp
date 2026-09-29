#pragma once

#include <cstddef>
#include <cstdint>

#include "transport/internal/control_channel.hpp"
#include "transport/internal/gpio_event_sampler.hpp"
#include "transport/internal/spi_chunk_sender.hpp"
#include "transport/transport_types.hpp"

namespace ft::transport {

class TransportService {
public:
    void initialize();
    void poll();
    const TransportStatus& status() const;

    void on_gpio4_interrupt();
    void on_gpio9_interrupt();

private:
    friend class internal::ControlChannel;

    void begin_new_epoch();
    bool ready_is_asserted() const;
    const std::uint8_t* chunk_address(
        std::uint8_t stream,
        std::uint8_t chunk
    ) const;

    TransportState state_{};
    internal::ControlChannel control_channel_{};
    internal::GpioEventSampler gpio_event_sampler_{};
    internal::SpiChunkSender spi_chunk_sender_{};

};

}  // namespace ft::transport

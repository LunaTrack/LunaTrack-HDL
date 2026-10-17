#pragma once

#include "clock/xclk_controller.hpp"
#include "transport/transport_service.hpp"

namespace ft::app {

class Application {
public:
  int run();

private:
  clock::XclkController xclk_controller{};
  transport::TransportService transport_service{};
};

} // namespace ft::app

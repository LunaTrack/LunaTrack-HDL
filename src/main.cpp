// Production MCU entry point. Keep this file small: initialization and runtime
// behavior belong to ft::app::Application and the services it owns.

#include "app/application.hpp"

int main() {
    ft::app::Application application;
    return application.run();
}

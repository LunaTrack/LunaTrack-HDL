// Board bring-up entry point, built only by [env:hw-test]. The production entry
// point stays in src/main.cpp.

#include "hw_test/hw_test.hpp"

int main() {
    ft::hw_test::HwTest hw_test;
    hw_test.run();
}

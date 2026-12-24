#include "camera/gc0308.hpp"

#include <util.h>

#include "log/log_ring.hpp"

#include "camera/gc0308_default_regs.hpp"

namespace ft::camera {

namespace {

// Register 0xFE on both pages: bit 7 soft reset, bit 4 CISCTL_restart_n, bit 0 page.
constexpr std::uint8_t REG_PAGE = 0xFEU;
constexpr std::uint8_t PAGE_MASK = 0x01U;
constexpr std::uint8_t NON_PAGE_BITS = 0xFEU;
constexpr std::uint8_t SOFT_RESET = 0xF0U;

// esp32-camera waits 80 ms after the soft reset and after the table.
constexpr std::uint32_t SETTLE_MS = 80U;

// Read-back is repeated after this delay to catch registers the sensor rewrites.
constexpr std::uint32_t PERSISTENCE_MS = 300U;
constexpr std::uint32_t CHECK_DELAYS_MS[] = { 0U, PERSISTENCE_MS };

// Settings applied after the default table. Register meanings are from the GC0308
// datasheet §6. The output size follows the mainline Linux driver
// (drivers/media/i2c/gc0308.c): the sensor window stays 648x488, the subsampler
// halves it to 320x240 and the crop window cuts the centred 224x224.
constexpr RegValue PAGE0_OVERRIDES[] = {
    // Output_format: 0x11 is "only Y" (one byte per pixel), upper bits kept from 0xA2.
    { 0x24U, 0xB1U },
    // output_en: data, PCLK, HSYNC and VSYNC drivers on.
    { 0x25U, 0x0FU },
    // sync_mode: HSYNC high valid (high during pixels), VSYNC low valid, PCLK allowed
    // around VSYNC and HSYNC (bits 4 and 5) and not gated in blanking (bit 3 clear),
    // so PCLK runs in blanking, and only the subsampler gates it (P1:0x53 bit 7),
    // while pixels are out. "Valid" means the level during the frame: with
    // VSYNC high valid (0x33) VSYNC stayed high (2.77 V average) and dvp.sv, which
    // treats VSYNC high as blanking, captured nothing. Low valid makes VSYNC high only
    // between frames, where dvp.sv resets its counters and arms capture on PCLK edges.
    // esp32-camera and Linux use 0x03, which also stops PCLK around the syncs.
    { 0x26U, 0x32U },
    // clk_div_mode: no division, as in Linux. PCLK is one per two MCLK cycles: a
    // 20 MHz XCLK measured a steady 10 MHz at TP24, and 0x11 gave 5 MHz. The 24.615
    // MHz XCLK gives about 12.3 MHz, under the 14 MHz FPGA constraint and 13 SYSCLK
    // cycles per pixel for the dvp.sv handshake (11 needed); turbo's 27.826 MHz
    // gives 13.9 MHz and 11.5 cycles.
    { 0x28U, 0x00U },
    // PAD_drv: the datasheet default, sync 8 mA, data 6 mA, PCLK 4 mA. The table
    // writes 0x00 (all weakest). PCLK readings that depended on these drive settings
    // came from a PCLK2-D0 solder short, where the stronger driver won; after the
    // repair 0x15 gives a steady 10 MHz at TP24.
    { 0x1FU, 0x15U },
    // Crop window on the subsampled 320x240 image: enable, y0 = 8, x0 = 48, 224x224.
    { 0x46U, 0x80U },
    { 0x47U, 0x08U },
    { 0x48U, 0x30U },
    { 0x49U, 0x00U },
    { 0x4AU, 0xE0U },
    { 0x4BU, 0x00U },
    { 0x4CU, 0xE0U },
};

constexpr RegValue PAGE1_OVERRIDES[] = {
    // Bayer_mode: bit 7 gates PCLK on the pixels the subsampler skips. dvp.sv takes one
    // pixel per PCLK edge while HSYNC is high, so with it clear each kept pixel takes two
    // edges: a row fills after 112 of them, 224 sensor columns left of centre over 448
    // sensor rows, a vertically squeezed image. esp32-camera sets it too. It has no
    // effect at 1:1. The low bits keep the 0x03 tail-pixel limit the sensor reports
    // after the default table.
    { 0x53U, 0x83U },
    // Subsample 1/2 in rows and columns, SUBMODE 0x03 and no N1/N2 offsets, as in Linux.
    { 0x54U, 0x22U },
    { 0x55U, 0x03U },
    { 0x56U, 0x00U },
    { 0x57U, 0x00U },
    { 0x58U, 0x00U },
    { 0x59U, 0x00U },
};

constexpr std::size_t PAGE0_OVERRIDE_COUNT = sizeof(PAGE0_OVERRIDES) / sizeof(PAGE0_OVERRIDES[0]);
constexpr std::size_t PAGE1_OVERRIDE_COUNT = sizeof(PAGE1_OVERRIDES) / sizeof(PAGE1_OVERRIDES[0]);

// The tables of a paced setup, in order. The read-back waits for PERSISTENCE_MS, the
// last check of configure(), which is the one that counts there.
struct SetupSection {
    const RegValue* table;
    std::size_t     count;
    std::uint8_t    page; // selected before the first entry
    bool            verify;
    std::uint32_t   settle_ms; // pause after the last entry
};

constexpr SetupSection SETUP_SECTIONS[] = {
    { GC0308_DEFAULT_REGS, GC0308_DEFAULT_REG_COUNT, 0U, false, SETTLE_MS },
    { PAGE0_OVERRIDES, PAGE0_OVERRIDE_COUNT, 0U, false, 0U },
    { PAGE1_OVERRIDES, PAGE1_OVERRIDE_COUNT, 1U, false, PERSISTENCE_MS },
    { PAGE0_OVERRIDES, PAGE0_OVERRIDE_COUNT, 0U, true, 0U },
    { PAGE1_OVERRIDES, PAGE1_OVERRIDE_COUNT, 1U, true, 0U },
};

constexpr std::size_t SETUP_SECTION_COUNT = sizeof(SETUP_SECTIONS) / sizeof(SETUP_SECTIONS[0]);

} // namespace

SccbStatus Gc0308::write(std::uint8_t reg, std::uint8_t value) {
    return this->bus.write_reg(ADDRESS, reg, value);
}

SccbStatus Gc0308::read(std::uint8_t reg, std::uint8_t& value) {
    return this->bus.read_reg(ADDRESS, reg, value);
}

// Changes only the page bit and keeps the other 0xFE bits, as the Linux driver's
// regmap paging does (selector_mask 0x01). A plain write of 0x00 or 0x01 would also
// clear CISCTL_restart_n.
SccbStatus Gc0308::select_page(std::uint8_t page) {
    std::uint8_t current = 0U;

    SccbStatus status = this->read(REG_PAGE, current);

    if (status != SccbStatus::OK) return status;
    if ((current & PAGE_MASK) == (page & PAGE_MASK)) return SccbStatus::OK;

    return this->write(REG_PAGE, (std::uint8_t) (((unsigned) current & NON_PAGE_BITS) | ((unsigned) page & PAGE_MASK)));
}

SccbStatus Gc0308::read_chip_id(std::uint8_t& id) {
    const SccbStatus status = this->select_page(0U);

    if (status != SccbStatus::OK) return status;

    return this->read(0x00U, id);
}

SccbStatus Gc0308::write_entry(const RegValue& entry) {
    return entry.reg == REG_PAGE ? this->select_page(entry.value) : this->write(entry.reg, entry.value);
}

bool Gc0308::write_table(const RegValue* table, std::size_t count) {
    for (std::size_t i = 0; i < count; i++) {
        const SccbStatus status = this->write_entry(table[i]);

        if (status != SccbStatus::OK) {
            LOG_ERROR("  write 0x%02X=0x%02X failed: %s\n",
                      (unsigned) table[i].reg,
                      (unsigned) table[i].value,
                      to_string(status));
            return false;
        }
    }

    return true;
}

// count and start_page have unrelated meanings; both call sites name them directly.
// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
std::uint32_t Gc0308::verify_table(const RegValue* table, std::size_t count, std::uint8_t start_page) {
    std::uint8_t  page = start_page;
    std::uint32_t mismatches = 0U;

    this->select_page(page);

    for (std::size_t i = 0; i < count; i++) {
        if (table[i].reg == REG_PAGE) {
            page = table[i].value & PAGE_MASK;
            this->select_page(page);
            continue;
        }

        std::uint8_t value = 0U;

        if (this->read(table[i].reg, value) != SccbStatus::OK || value != table[i].value) {
            if (mismatches < 12U) {
                LOG_INFO("  P%u:0x%02X wrote 0x%02X read 0x%02X\n",
                         (unsigned) page,
                         (unsigned) table[i].reg,
                         (unsigned) table[i].value,
                         (unsigned) value);
            }
            mismatches++;
        }
    }

    this->select_page(0U);

    return mismatches;
}

Gc0308Result Gc0308::configure() {
    // Soft reset returns every register to its power-on default.
    if (this->write(REG_PAGE, SOFT_RESET) != SccbStatus::OK) {
        LOG_ERROR("  soft reset failed");
        return Gc0308Result::SCCB_FAILED;
    }

    UTIL_IdleMs(SETTLE_MS);

    LOG_INFO("  writing %u default registers (esp32-camera table)\n", (unsigned) GC0308_DEFAULT_REG_COUNT);
    if (!this->write_table(GC0308_DEFAULT_REGS, GC0308_DEFAULT_REG_COUNT)) return Gc0308Result::SCCB_FAILED;

    UTIL_IdleMs(SETTLE_MS);

    const std::uint32_t table_mismatches = this->verify_table(GC0308_DEFAULT_REGS, GC0308_DEFAULT_REG_COUNT, 0U);

    LOG_INFO("  default table read-back: %u of %u differ (AEC/AWB registers update themselves)\n",
             (unsigned) table_mismatches,
             (unsigned) GC0308_DEFAULT_REG_COUNT);

    LOG_INFO("  applying Y-only, sync, PCLK, subsample and 224x224 crop settings\n");

    if (this->select_page(0U) != SccbStatus::OK || !this->write_table(PAGE0_OVERRIDES, PAGE0_OVERRIDE_COUNT))
        return Gc0308Result::SCCB_FAILED;
    if (this->select_page(1U) != SccbStatus::OK || !this->write_table(PAGE1_OVERRIDES, PAGE1_OVERRIDE_COUNT))
        return Gc0308Result::SCCB_FAILED;

    // Check immediately and again after a delay: earlier, P1:0x54 read back correctly
    // and then reverted. A mismatch at the last check fails the configuration.
    std::uint32_t last_mismatches = 0U;

    for (const std::uint32_t delay_ms : CHECK_DELAYS_MS) {
        UTIL_IdleMs(delay_ms);

        const std::uint32_t page0 = this->verify_table(PAGE0_OVERRIDES, PAGE0_OVERRIDE_COUNT, 0U);
        const std::uint32_t page1 = this->verify_table(PAGE1_OVERRIDES, PAGE1_OVERRIDE_COUNT, 1U);

        LOG_INFO("  settings read-back after %u ms: page 0 %u of %u differ, page 1 %u of %u differ\n",
                 (unsigned) delay_ms,
                 (unsigned) page0,
                 (unsigned) PAGE0_OVERRIDE_COUNT,
                 (unsigned) page1,
                 (unsigned) PAGE1_OVERRIDE_COUNT);

        last_mismatches = page0 + page1;
    }

    if (this->select_page(0U) != SccbStatus::OK) return Gc0308Result::SCCB_FAILED;

    return last_mismatches == 0U ? Gc0308Result::OK : Gc0308Result::VERIFY_FAILED;
}

void Gc0308Setup::start() {
    this->reset_done = false;
    this->page_selected = false;
    this->section = 0U;
    this->index = 0U;
}

Gc0308Setup::Progress Gc0308Setup::step(std::uint32_t& pause_ms) {
    pause_ms = 0U;

    // Soft reset returns every register to its power-on default.
    if (!this->reset_done) {
        if (this->sensor.write(REG_PAGE, SOFT_RESET) != SccbStatus::OK) return Progress::SCCB_FAILED;
        this->reset_done = true;
        pause_ms = SETTLE_MS;
        return Progress::WORKING;
    }

    // The page of a table is a step of its own.
    const SetupSection& current = SETUP_SECTIONS[this->section];
    if (!this->page_selected) {
        if (this->sensor.select_page(current.page) != SccbStatus::OK) return Progress::SCCB_FAILED;
        this->page_selected = true;
        return Progress::WORKING;
    }

    const RegValue& entry = current.table[this->index];
    if (current.verify) {
        std::uint8_t value = 0U;
        if (this->sensor.read(entry.reg, value) != SccbStatus::OK) return Progress::SCCB_FAILED;
        if (value != entry.value) return Progress::VERIFY_FAILED;
    } else if (this->sensor.write_entry(entry) != SccbStatus::OK) {
        return Progress::SCCB_FAILED;
    }

    if (++this->index < current.count) return Progress::WORKING;

    // On to the next table.
    pause_ms = current.settle_ms;
    this->index = 0U;
    this->page_selected = false;
    return ++this->section < SETUP_SECTION_COUNT ? Progress::WORKING : Progress::DONE;
}

void Gc0308::report(std::uint32_t xclk_hz) {
    std::uint8_t r[0x50] = {};

    this->select_page(0U);

    for (std::uint8_t reg = 0x00U; reg < 0x50U; reg++) this->read(reg, r[reg]);

    std::uint8_t page_select = 0U;
    std::uint8_t subsample = 0U;
    std::uint8_t subsample_mode = 0U;

    this->read(REG_PAGE, page_select);
    this->select_page(1U);
    this->read(0x54U, subsample);
    this->read(0x55U, subsample_mode);
    this->select_page(0U);

    // Datasheet §4: row_time = Hb + Sh_delay + win_width + 4 and
    // frame = VB + win_height rows (Vt = win_height - 8, plus 8 dummy rows).
    const std::uint32_t hb = ((std::uint32_t) (r[0x0F] & 0x0FU) << 8U) | r[0x01];
    const std::uint32_t vb = ((std::uint32_t) (r[0x0F] >> 4U) << 8U) | r[0x02];
    const std::uint32_t sh_delay = r[0x12];
    const std::uint32_t win_height = ((std::uint32_t) (r[0x09] & 0x01U) << 8U) | r[0x0A];
    const std::uint32_t win_width = ((std::uint32_t) (r[0x0B] & 0x03U) << 8U) | r[0x0C];
    const std::uint32_t row_time = hb + sh_delay + win_width + 4U;
    const std::uint32_t frame_rows = vb + win_height;
    const std::uint32_t mclk_divider = (((std::uint32_t) r[0x28] >> 4U) & 0x07U) + 1U;
    const std::uint32_t crop_y0 = (((std::uint32_t) r[0x46] >> 4U) & 0x03U) << 8U | r[0x47];
    const std::uint32_t crop_x0 = ((std::uint32_t) r[0x46] & 0x07U) << 8U | r[0x48];
    const std::uint32_t crop_height = ((std::uint32_t) r[0x49] & 0x01U) << 8U | r[0x4A];
    const std::uint32_t crop_width = ((std::uint32_t) r[0x4B] & 0x03U) << 8U | r[0x4C];

    LOG_INFO("  ID 0x%02X | 0xFE=0x%02X | format 0x24=0x%02X | output_en 0x25=0x%02X | sync 0x26=0x%02X | clk_div "
             "0x28=0x%02X\n",
             (unsigned) r[0x00],
             (unsigned) page_select,
             (unsigned) r[0x24],
             (unsigned) r[0x25],
             (unsigned) r[0x26],
             (unsigned) r[0x28]);
    LOG_INFO("  sensor window %ux%u, subsample P1:0x54=0x%02X 0x55=0x%02X, crop %s at x %u y %u, %ux%u\n",
             (unsigned) win_width,
             (unsigned) win_height,
             (unsigned) subsample,
             (unsigned) subsample_mode,
             (r[0x46] & 0x80U) != 0U ? "on" : "off",
             (unsigned) crop_x0,
             (unsigned) crop_y0,
             (unsigned) crop_width,
             (unsigned) crop_height);
    LOG_INFO("  timing: Hb %u, Sh_delay %u, VB %u -> row %u units, frame %u rows, MCLK / %u\n",
             (unsigned) hb,
             (unsigned) sh_delay,
             (unsigned) vb,
             (unsigned) row_time,
             (unsigned) frame_rows,
             (unsigned) mclk_divider);

    // One unit is one PCLK, two divided MCLK cycles: with a 20 MHz XCLK this gives
    // 1000 x 500 units = 50 ms, and stage 3 measured a 52 ms frame period.
    const std::uint32_t unit_hz = xclk_hz / (2U * mclk_divider);
    const std::uint32_t frame_units = row_time * frame_rows;
    const std::uint32_t fps_x10 = frame_units == 0U ? 0U : (unit_hz * 10U) / frame_units;

    LOG_INFO("  1 unit = 1 PCLK (%u Hz): about %u.%u fps\n",
             (unsigned) unit_hz,
             (unsigned) (fps_x10 / 10U),
             (unsigned) (fps_x10 % 10U));
}

} // namespace ft::camera

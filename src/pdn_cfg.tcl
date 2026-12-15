# Power grid for KPE-01 on the Tiny Tapeout CMOS5L shuttle.
#
# TopMetal1 is reserved for the chip-level power grid on this shuttle: the
# precheck rejects any TopMetal1 or TopVia1 shape in the project GDS. The PDK's
# default LibreLane grid puts its horizontal stripes there, which is what run
# 49425232606 built, and the precheck rejected it:
#
#   Forbidden layer TopMetal1.drawing found in tt_um_kpe01.gds
#   Unexpected port layer in LEF: VGND is on layer TopMetal1
#   Invalid layers in GDS: {(126, 0), (126, 2), (126, 25), (125, 0)}
#
# The precheck also requires every rectangle of every power port in the LEF to
# be on Metal4, at least 2.1 um wide, no more than 10 um from the bottom edge
# and no more than 10 um from the top edge. A horizontal strap can never satisfy
# both edge rules, so the only grid that passes is full-height vertical stripes
# on Metal4, extended to the die boundary:
#
#   - Metal4, the top layer this shuttle allows a project to use
#   - 2.1 um wide, the shuttle's minimum power pin width
#   - extended to the die boundary, so each stripe runs from y=0 to the die top
#   - single layer, because a second stripe layer would put rectangles of
#     another layer on the same power port and fail the layer rule
#
# The stripes feed the Metal1 standard-cell rails. The metal budget this takes
# from the router is 2.1 um of every 50 um of Metal4, about 4.2% of the layer,
# against 2.0% before, so routing capacity barely moves; IR drop is what to
# watch, and the flow's power-grid check is the one that will say.

set ::env(PDN_MULTILAYER) 0
set ::env(PDN_VERTICAL_LAYER) Metal4
set ::env(PDN_VWIDTH) 2.1
set ::env(PDN_VPITCH) 50.0
set ::env(PDN_VOFFSET) 10.0
set ::env(PDN_VSPACING) 2.0
set ::env(PDN_EXTEND_TO) boundary
set ::env(PDN_ENABLE_PINS) 1
set ::env(PDN_ENABLE_RAILS) 1
set ::env(PDN_CORE_RING) 0

# The compatibility layer in read_pdn_cfg copies PDN_* to FP_PDN_* before this
# file is sourced, so keep both names in step for anything still reading FP_.
foreach {suffix value} {
    MULTILAYER 0
    VERTICAL_LAYER Metal4
    VWIDTH 2.1
    VPITCH 50.0
    VOFFSET 10.0
    VSPACING 2.0
    EXTEND_TO boundary
    ENABLE_PINS 1
    ENABLE_RAILS 1
    CORE_RING 0
} {
    set ::env(FP_PDN_$suffix) $value
}

# Everything else the grid needs (global connections, voltage domain, rails,
# macro grid) comes from LibreLane's own script, which reads the values above.
source $::env(SCRIPTS_DIR)/openroad/common/pdn_cfg.tcl

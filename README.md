# 2D 8×8 DCT Hardware Accelerator --- Verilog RTL

A hardware implementation of a **two-dimensional 8×8 Discrete Cosine
Transform (2D-DCT)** for image-processing applications. The project is
based on the modified Loeffler architecture described by Sadaghiani and
Ghanbari, and is developed in Verilog HDL with simulation and
ASIC/physical-design exploration.

The design processes image data in 8×8 blocks. A separable 2D-DCT is
formed from 1D transform operations, with intermediate data
storage/transposition between the row and column stages. The project
also explores the paper's row-comparison / Threshold Set and Comparison
(TSC) concept for reducing redundant transform work.

> **Scope:** This repository focuses on the DCT hardware and
> coefficient-generation flow. It is not, by itself, a complete JPEG
> encoder: quantization, entropy coding, and bitstream generation are
> outside the scope unless added separately.

------------------------------------------------------------------------

## Contents

-   [Project objectives](#project-objectives)
-   [Architecture overview](#architecture-overview)
-   [Processing flow](#processing-flow)
-   [Repository structure](#repository-structure)
-   [Simulation and verification](#simulation-and-verification)
-   [Implementation and reports](#implementation-and-reports)
-   [Image and coefficient results](#image-and-coefficient-results)
-   [How to run](#how-to-run)
-   [Reference paper and background
    references](#reference-paper-and-background-references)
-   [Notes and limitations](#notes-and-limitations)

## Project objectives

-   Implement an 8-point 1D DCT engine and use it to build an 8×8 2D-DCT
    datapath.
-   Use a modified Loeffler-style flow to reduce arithmetic complexity
    compared with a direct matrix-multiplication implementation.
-   Organize the 2D transform as row processing, intermediate
    transpose/storage, and column processing.
-   Explore pipelined operation and TSC-based row comparison / reuse.
-   Verify the RTL using testbenches and simulation waveforms.
-   Evaluate the design through synthesis and physical-design tools,
    retaining timing, utilization, power, schematic, floorplan,
    placement, CTS, and routing evidence.

## Architecture overview

The 2D-DCT is separable:

\[ F = C f C\^T \]

where `f` is an 8×8 input block, `C` is the 8-point DCT transform
matrix, and `F` is the 8×8 frequency-domain coefficient block. The
equation describes the mathematical operation; the RTL uses a fast
structured datapath rather than implementing the matrix multiplication
directly.

### Main datapath stages

1.  **Input / block handling** --- supplies an 8×8 block of image
    samples to the transform.
2.  **Row-wise 1D DCT** --- transforms each row using the pipelined
    8-point DCT datapath.
3.  **Intermediate storage and transpose** --- stores the first-pass
    results and presents the transposed data for the second pass.
4.  **Column-wise 1D DCT** --- transforms the columns, producing the 8×8
    2D-DCT coefficient block.
5.  **TSC / control path** --- the design includes TSC-related RTL
    (`dct2d_tsc.v`, `tsc_unit.v`) for row comparison and control of the
    transform flow.
6.  **Coefficient output** --- makes the resulting frequency-domain
    coefficients available to the output/testbench flow.

The design work also includes fixed-point arithmetic and scaling
considerations (including the Safe Scaling Unit concept discussed during
development). The exact bit widths, binary-point positions, rounding
rules, and saturation behavior should be taken from the current RTL
implementation; they are not specified here because they are not
established by the repository overview alone.

### Modified Loeffler background

The Loeffler 8-point algorithm is a fast DCT factorization. The commonly
cited form uses 11 multiplications and 29 additions for an 8-point 1D
DCT. The reference paper adapts the transform datapath and adds a
TSC-based computation-reduction technique. These are
**reference-architecture figures**, not a claim that this repository has
independently measured exactly the same operation count or performance.

## Processing flow

``` text
512×512 grayscale image
          |
          v
   Divide into 8×8 blocks
          |
          v
    Row-wise 1D DCT
          |
          v
 Intermediate storage /
      transpose
          |
          v
   Column-wise 1D DCT
          |
          v
  8×8 DCT coefficient blocks
          |
          v
 Coefficient output / HEX data
```

The Python notebook is used for image preparation, reference processing,
and/or result visualization. The RTL and testbenches are maintained
separately under `rtl/` and `testbench/`.

## Repository structure

The following tree is based on the project files visible in the supplied
repository screenshots. `images/` and `results/` are retained as
separate asset directories.

``` text
.
├── gds/
│   └── dct2d_top.gds
├── images/
│   ├── clk_freq_final.png
│   ├── clk_interaction_final.png
│   ├── final_timing.png
│   ├── final_utilization_1.png
│   ├── genus_report_gates.png
│   ├── genus_report_stats.png
│   ├── genus_report_timing.png
│   ├── genus_schematic_core.png
│   ├── genus_schematic_top.png
│   ├── innovus_cts.png
│   ├── innovus_drc_clean.png
│   ├── innovus_floorplan_power.png
│   ├── innovus_placement.png
│   ├── innovus_routed.png
│   ├── power_final_1.png
│   ├── simvision_blk0_output_zoom.png
│   ├── simvision_blk1_bypass_zoom.png
│   ├── simvision_overview_blk0_blk1.png
│   └── simvision_tsc_pipeline_zoom.png
├── Python/
│   └── DCT_implementation.ipynb
├── results/
│   ├── blk_0_sim_final_1.png
│   ├── blk_1_sim_final_1.png
│   ├── blk_2_sim_final_1.png
│   ├── final_sim_op_1.png
│   ├── result_input.jpeg
│   ├── result_output.jpeg
│   └── result.jpeg
├── rtl/
│   ├── dct2d_top.v
│   ├── dct2d_tsc.v
│   ├── dct8_pipe.v
│   └── tsc_unit.v
└── testbench/
    ├── tb_dct2d_image_2.v
    ├── tb_dct2d_vivado.v
    ├── vectors_gold.hex
    └── vectors_in.hex
```

**Directory descriptions**

  -----------------------------------------------------------------------
  Directory                           Purpose
  ----------------------------------- -----------------------------------
  `rtl/`                              Synthesizable Verilog modules for
                                      the 2D-DCT, 1D DCT pipeline, TSC
                                      unit, and top-level integration.

  `testbench/`                        Simulation testbenches and input /
                                      golden-vector HEX files.

  `Python/`                           Notebook for image preparation,
                                      software-side processing, and
                                      visualization.

  `results/`                          Image outputs and simulation-result
                                      snapshots.

  `images/`                           Tool screenshots: Genus
                                      reports/schematics, Innovus
                                      implementation stages, timing,
                                      power, utilization, and SimVision
                                      waveforms.

  `gds/`                              GDSII layout output for the
                                      top-level design.
  -----------------------------------------------------------------------

## Simulation and verification

The repository contains two testbench entry points:

-   `testbench/tb_dct2d_image_2.v` --- image-oriented testbench.
-   `testbench/tb_dct2d_vivado.v` --- Vivado-oriented testbench.

The testbench directory also contains:

-   `vectors_in.hex` --- input test vectors.
-   `vectors_gold.hex` --- golden/reference vectors.

Simulation evidence is retained in `results/` and `images/`, including
block-level outputs, pipeline waveforms, and TSC/bypass activity.

### Example simulation evidence

  ----------------------------------------------------------------------------------------
  Evidence                            Screenshot
  ----------------------------------- ----------------------------------------------------
  Block 0 simulation output           ![Block 0 simulation](results/blk_0_sim_final_1.png)

  Block 1 simulation output           ![Block 1 simulation](results/blk_1_sim_final_1.png)

  Block 2 simulation output           ![Block 2 simulation](results/blk_2_sim_final_1.png)

  Final simulation output             ![Final simulation
                                      output](results/final_sim_op_1.png)

  SimVision block 0 output            ![SimVision block
                                      0](images/simvision_blk0_output_zoom.png)

  SimVision block 1 bypass            ![SimVision block 1
                                      bypass](images/simvision_blk1_bypass_zoom.png)

  TSC pipeline waveform               ![TSC pipeline
                                      waveform](images/simvision_tsc_pipeline_zoom.png)

  Block 0 / block 1 overview          ![SimVision
                                      overview](images/simvision_overview_blk0_blk1.png)
  ----------------------------------------------------------------------------------------

## Implementation and reports

The project includes a hardware implementation flow with Genus and
Innovus evidence, plus a GDSII output.

### Synthesis evidence

  ---------------------------------------------------------------------------------
  Report / view                       Screenshot
  ----------------------------------- ---------------------------------------------
  Gate report                         ![Genus gate
                                      report](images/genus_report_gates.png)

  Design statistics                   ![Genus
                                      statistics](images/genus_report_stats.png)

  Timing report                       ![Genus timing
                                      report](images/genus_report_timing.png)

  Core schematic                      ![Genus core
                                      schematic](images/genus_schematic_core.png)

  Top-level schematic                 ![Genus top
                                      schematic](images/genus_schematic_top.png)
  ---------------------------------------------------------------------------------

### Physical-design evidence

  --------------------------------------------------------------------------------
  Stage                               Screenshot
  ----------------------------------- --------------------------------------------
  Floorplan / power planning          ![Innovus floorplan and
                                      power](images/innovus_floorplan_power.png)

  Placement                           ![Innovus
                                      placement](images/innovus_placement.png)

  Clock-tree synthesis                ![Innovus CTS](images/innovus_cts.png)

  Routed design                       ![Innovus routed
                                      design](images/innovus_routed.png)

  DRC-clean view                      ![Innovus DRC
                                      clean](images/innovus_drc_clean.png)

  GDSII output                        `gds/dct2d_top.gds`
  --------------------------------------------------------------------------------

### Timing, power, and utilization evidence

  ------------------------------------------------------------------------------------
  Metric category                     Screenshot
  ----------------------------------- ------------------------------------------------
  Final timing                        ![Final timing](images/final_timing.png)

  Clock frequency                     ![Clock frequency](images/clk_freq_final.png)

  Clock interaction                   ![Clock
                                      interaction](images/clk_interaction_final.png)

  Final utilization                   ![Final
                                      utilization](images/final_utilization_1.png)

  Power report                        ![Final power](images/power_final_1.png)
  ------------------------------------------------------------------------------------

The screenshots are included as report evidence. Numeric area, cell
count, delay, operating frequency, and power values should be
transcribed from the original tool reports before being quoted in a
paper or project comparison; the screenshots in the supplied overview
are not sufficiently legible to establish those values reliably.

## Image and coefficient results

The image-result directory contains the following files:

  -----------------------------------------------------------------------
  File                                Role
  ----------------------------------- -----------------------------------
  `results/result_input.jpeg`         Input image used in the
                                      image-processing result set.

  `results/result_output.jpeg`        Output image saved by the
                                      processing flow.

  `results/result.jpeg`               Additional image result /
                                      visualization.
  -----------------------------------------------------------------------

The DCT output is a set of frequency-domain coefficients, not a
reconstructed grayscale image. A coefficient visualization is useful for
inspecting the frequency distribution, but it should not be confused
with the spatial-domain input image. Reconstructing an image requires a
matching inverse DCT and consistent fixed-point scaling.

## How to run

The exact simulator commands, tool versions, and compile order depend on
the local installation and project setup. The following is the
recommended workflow:

1.  Clone the repository.
2.  Open the RTL and testbench directories in your simulator project.
3.  Add the RTL source files:
    -   `rtl/dct8_pipe.v`
    -   `rtl/tsc_unit.v`
    -   `rtl/dct2d_tsc.v`
    -   `rtl/dct2d_top.v`
4.  Select the intended testbench:
    -   `testbench/tb_dct2d_vivado.v` for the Vivado-oriented
        simulation, or
    -   `testbench/tb_dct2d_image_2.v` for the image-oriented
        simulation.
5.  Ensure the testbench can locate `vectors_in.hex`,
    `vectors_gold.hex`, and any image/coefficient data files it reads.
    Set the simulator working directory or file paths accordingly.
6.  Run simulation and inspect the output and waveform.
7.  Use the Genus / Innovus scripts and technology setup associated with
    your own environment to reproduce synthesis and physical-design
    results.

## Reference paper and background references

### Primary architecture reference

A. K. Sadaghiani and M. Ghanbari, **"An Optimized Hardware Design for
High Speed 2D-DCT Processor Based on Modified Loeffler Architecture,"**
27th Iranian Conference on Electrical Engineering (ICEE), 2019.

-   DOI:
    [10.1109/IRANIANCEE.2019.8786608](https://doi.org/10.1109/IRANIANCEE.2019.8786608)
-   Paper listing:
    [Academia.edu](https://www.academia.edu/70301225/An_Optimized_Hardware_Design_for_high_speed_2D_DCT_processor_based_on_modified_Loeffler_architecture)

The paper describes a modified Loeffler-based 2D-DCT datapath and a
Threshold Set and Comparison (TSC) method that compares rows in the DCT
domain to reduce repeated computation. Its reported implementation uses
VHDL on an Artix-7 FPGA with Vivado 2018.2 and reports a 207 MHz clock
frequency. **That frequency and the paper's hardware-resource figures
belong to the published reference design, not to this Verilog
repository.**

### Additional DCT references cited by the primary paper

1.  W. Hsiung Chen, C. Smith, and S. Fralick, "A Fast Computational
    Algorithm for the Discrete Cosine Transform," *IEEE Transactions on
    Communications*, vol. 25, no. 9, pp. 1004--1009, 1977.
2.  B. G. Lee, "A New Algorithm to Compute the Discrete Cosine
    Transform," *IEEE Transactions on Acoustics, Speech and Signal
    Processing*, vol. 32, no. 6, pp. 1243--1245, 1984.
3.  H. S. Hou, "A Fast Recursive Algorithm for Computing the Discrete
    Cosine Transform," *IEEE Transactions on Acoustics, Speech and
    Signal Processing*, vol. 35, no. 10, pp. 1455--1461, 1987.
4.  C. Loeffler, A. Ligtenberg, and G. S. Moschytz, "Practical Fast 1-D
    DCT Algorithms with 11 Multiplications," *Proceedings of ICASSP*,
    Glasgow, UK, 1989.
5.  C. W. Kok, "Fast Algorithm for Computing Discrete Cosine Transform,"
    *IEEE Transactions on Signal Processing*, vol. 45, no. 3,
    pp. 757--760, 1997.
6.  M. El Aakif, S. Belkouch, N. Chabini, and M. M. Hassani, "Low Power
    and Fast DCT Architecture Using Multiplier-Less Method," *2011
    Faible Tension Faible Consommation (FTFC)*, Marrakech, Morocco,
    2011.
7.  J. Liang and T. D. Tran, "Fast Multiplierless Approximations of the
    DCT With the Lifting Scheme," *IEEE Transactions on Signal
    Processing*, vol. 49, no. 12, pp. 3032--3044, 2001.
8.  M. Jridi, A. Alfalou, and P. K. Meher, "Optimized Architecture Using
    a Novel Subexpression Elimination on Loeffler Algorithm for
    DCT-Based Image Compression," *VLSI Design*, vol. 2012, 2012.
9.  Z. Wu, J. Sha, Z. Wang, L. Li, and M. Gao, "An Improved Scaled DCT
    Architecture," *IEEE Transactions on Consumer Electronics*, vol. 55,
    no. 2, pp. 685--689, 2009.
10. V. V. Kajagar, S. M. Ashraf Ansari, J. N. Swaminathan, and S.
    Rajasekaran, "Quality and Complexity Measurement of 2D-DCT
    Architecture Using Loeffler Algorithm Along With CSD and CSE,"
    *International Symposium on Signal Processing and Intelligent
    Recognition Systems*, Springer, 2018.

## Notes and limitations

-   This repository's visible RTL file list is the source of truth for
    module names. The design description above does not imply that every
    conceptual block is a separate Verilog file.
-   The project tree shows `dct2d_top.v`, `dct2d_tsc.v`, `dct8_pipe.v`,
    and `tsc_unit.v`; the exact internal implementation and interface
    definitions should be checked in those files.
-   The supplied screenshots show report categories, but not legible
    numeric report values. Do not present the reference paper's 207 MHz
    as this project's measured frequency.
-   Fixed-point width, scaling, rounding, overflow handling, and exact
    SSU behavior should be documented from the final RTL.
-   Add the actual input image, generated coefficient file, scripts,
    constraints, and tool/version information if they are intended to be
    part of the public reproducibility package.

------------------------------------------------------------------------

## Acknowledgement

This project is developed for learning and experimentation in digital
VLSI design, Verilog RTL development, DCT datapath architecture,
simulation, synthesis, and physical-design implementation.

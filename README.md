# Photonics Lab Toolkit: Laser Control & Spectrum Analysis

This repository contains a comprehensive suite of high-level MATLAB scripts for the automated characterization of tunable lasers. The code provides the core logic for orchestrating complex measurement sequences like L-I-V curves, raster scans (T vs. I), and synchronized dual-laser sweeps.

## 📂 Repository Contents

### 🔴 Laser Control & L-I-V Characterization
*Hardware: Koheron CTL200 (Laser Driver) & Thorlabs PM400 (Power Meter)*

| File | Description |
| :--- | :--- |
| **`LIV_Measurement_Koheron.m`** | **Main Script.** Performs automated L-I-V (Light-Current-Voltage) characterization with smart temperature stabilization. |
| **`Thermistor_Calibration.m`** | Calibrates the Thermistor R-T curve to determine accurate coefficients (`CAL_A`, `CAL_B`) for temperature control. |
| **`PID_Tuning_Koheron.m`** | Interactive tool for tuning PID parameters of the TEC controller via Step Response analysis. |
| **`Simple_PowerMeter_Test.m`** | Diagnostic script. Connects to the Thorlabs PM400 via USB/VISA and displays real-time readings. |

### 🔵 RF Spectrum Analysis
*Hardware: Rohde & Schwarz FPL1007 (Spectrum Analyzer)*

| File | Description |
| :--- | :--- |
| **`SingleLaser_Sweep_T_I.m`** | Performs a raster scan (Temperature vs. Current) for a **single** laser source, capturing RF spectra at each step. |
| **`DualLaser_Sync_CounterSweep.m`** | Performs a synchronized, counter-directional sweep for **two** lasers simultaneously. |

### 🟢 Optical Spectrum Analysis (OSA)
*Hardware: Yokogawa AQ6375 (Optical Spectrum Analyzer)*

| File | Description |
| :--- | :--- |
| **`SingleLaser_OSA_Control.m`** | Performs an optical spectral scan (Temp vs Current) for a **single** laser using the Yokogawa AQ6375. |
| **`DualLaser_OSA_Control.m`** | **Main Experiment.** Performs a synchronized counter-sweep of two lasers while acquiring optical spectra. |

### 🟣 Data Analysis & Calibration
*Post-processing tools & System Calibration*

| File | Description |
| :--- | :--- |
| **`Data_Analysis_Beat_Finder.m`** | **Post-Processing.** Automated tool to scan large datasets of `.mat` files. It identifies, scores, and ranks signal regions containing significant beating/oscillations. |
| **`Measure_Noise_Floor.m`** | Acquires the system noise floor (with lasers turned OFF) to establish a baseline for spectral measurements. |

## 📦 Core Dependencies & Drivers (Not Included)

**IMPORTANT:** This repository contains the high-level **automation logic** and **measurement scripts** only. The low-level hardware drivers used to communicate with the spectrum analyzers are not included in this public release to respect the intellectual property of the laboratory.

The following driver files are required for the scripts to run and must be provided by the user:
*   `RS_RFSA_GetSpectrum.m` (for Rohde & Schwarz)
*   `OSA_Initialize.m` (for Yokogawa)
*   `OSA_GetSpectrum.m` (for Yokogawa)
*   And other `OSA_*` helper functions.

Users are expected to implement these based on the manufacturer's programming manuals or use drivers provided by their institution.

## ⚙️ Hardware Requirements

*   **Spectrum Analyzer (RF):** Rohde & Schwarz FPL1007 (Interface: Ethernet/LAN).
*   **Optical Spectrum Analyzer:** Yokogawa AQ6375 (Interface: Ethernet/LAN).
*   **Laser Driver:** Koheron CTL200 (Interface: USB Serial Port).
*   **Power Meter:** Thorlabs PM400 (Interface: USB via VISA).
*   **Workstation:** PC with MATLAB installed.

## 💻 Software Prerequisites

*   **MATLAB** (R2020a or newer recommended).
*   **Instrument Control Toolbox** (Required for `visadev`, `serialport` and `tcpclient`).
*   **VISA Drivers** (e.g., NI-VISA or R&S VISA) installed on the host machine.

## 🚀 How to Run

1.  **Clone the repository** and add your own hardware driver files (see `Core Dependencies` section above).
2.  **Verify Hardware Connections:**
    *   Check IP addresses for the R&S and Yokogawa analyzers.
    *   Check COM ports for the Laser Drivers in Windows Device Manager.
3.  **Update Configuration:**
    Open the desired `.m` file and modify the configuration section at the top:
    ```matlab
    % --- HARDWARE ADDRESSES ---
    LD_PORT = 'COMx'; % Update with your COM port
    OSA_IP = '<YOUR_IP_ADDRESS>'; % e.g., '192.168.1.100'
    RS_VISA_ADDRESS = 'TCPIP0::<YOUR_IP_ADDRESS>::inst0::INSTR';
    PM_VISA_ADDRESS = 'USB0::...'; % Update with your VISA address
    ```
4.  **Run the script** in MATLAB.

## 👥 Authors & Credits

**Project Author & Maintainer:**
*   **Michał Biel**
    *   *Automation Logic, Measurement Scripts, Data Analysis.*

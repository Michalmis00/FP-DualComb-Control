% =========================================================================
% SCRIPT: DualLaser_Sync_CounterSweep.m
% =========================================================================
% DESCRIPTION:
%   This script executes an automated spectral characterization of a
%   dual tunable laser system using the Rohde & Schwarz FPL1007
%   spectrum analyzer.
%
% OPERATING PRINCIPLE:
%   The program performs a synchronized "vector scan" across two domains:
%   Temperature (T) and Current (I). The scan controls two lasers
%   simultaneously using defined vector pairs (often in opposing directions):
%     - Outer Loop: Iterates through Temperature steps (T1 & T2 pairs).
%     - Inner Loop: Iterates through Current steps (I1 & I2 pairs).
%
% HARDWARE CONFIGURATION:
%   1. Spectrum Analyzer: R&S FPL1007 (Interface: VISA/LAN).
%   2. Laser Drivers: 2x Custom Drivers (Interface: Serial/COM).
%
% DATA OUTPUT:
%   For each measurement point, the following files are generated:
%     - .MAT file: Workspace variables (frequency, power, setpoints).
%     - .TXT file: Raw data points (suitable for Origin/Excel import).
%     - .PNG file: Real-time spectrum plot.
%   Files are organized in a directory structure:
%   ./Data_Matrix_Scans/[Timestamp]/[Temp_Pair_Folder]/[Filename]
%
% AUTHOR: Michał Biel 
% LAST MODIFIED: 2025-12-15 
% =========================================================================

clear all; close all; clc;

% Clean up any existing instrument connections to avoid conflicts
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: MEASUREMENT SETTINGS AND DATA MANAGEMENT
% =========================================================================

% >>> CALIBRATION COEFFICIENTS (R-T Conversion) <<<
% These constants convert the target Temperature (°C) into the required
% Thermistor Resistance (Ohms) for the laser controller.
CAL_A = -0.002091; % °C/Ohm (Slope)
CAL_B = 46.2244;   % °C (Intercept)
tempToResistance = @(T) (T - CAL_B) / CAL_A; % Anonymous function for conversion

% --- DEFINING TARGET MEASUREMENT RANGES ---

% >>> TEMPERATURE SWEEP VECTORS <<<
% Define the sequence of temperature points for Laser 1 and Laser 2.
% IMPORTANT: The script iterates through these vectors index-by-index (Paired).
%   - Step 1 uses: T1_sweep_vec(1) AND T2_sweep_vec(1)
%   - Step N uses: T1_sweep_vec(N) AND T2_sweep_vec(N)
% Edit the arrays below to define the scan trajectory (increasing or decreasing).
T1_sweep_vec = [26.0, 25.8]; 
T2_sweep_vec = [20.0, 20.2];

% >>> CURRENT SWEEP VECTORS <<<
% Define the sequence of current points.
% Syntax: [Start_Value : Step_Size : End_Value]
% NOTE: Ensure the Step_Size sign (+/-) matches the direction (Start vs End).
I1_sweep_vec = [460 : -0.5 : 400]; % Laser 1 Current trajectory
I2_sweep_vec = [60 : 0.5 : 120];   % Laser 2 Current trajectory

% >>> SAFETY CHECK <<<
% Ensure that both lasers have the same number of steps defined.
% If vectors differ in length, the loop structure would fail.
assert(numel(T1_sweep_vec) == numel(T2_sweep_vec), 'Temperature vectors T1 and T2 must have the same length!');
assert(numel(I1_sweep_vec) == numel(I2_sweep_vec), 'Current vectors I1 and I2 must have the same length!');

% Automatic conversion: Transform target Temp (°C) to Resistance (kOhm/Ohm)
% The laser driver expects resistance values, not degrees Celsius.
R1_sweep_vec = tempToResistance(T1_sweep_vec);
R2_sweep_vec = tempToResistance(T2_sweep_vec);
fprintf('Temperature -> Resistance conversion completed.\n');

% --- TIMING SETTINGS (Wait times) ---
laserTurnOnPause = 2;         % Time to wait after enabling the laser output
temperatureStablePause = 120; % Time to wait for temperature stabilization (Thermal equilibrium)
currentStablePause = 1;       % Time to wait for current stabilization

% --- HARDWARE CONNECTION SETTINGS ---
% CRITICAL: Verify these addresses before every measurement session!
% Physical connections (USB ports) and Network IPs can change after restarts.

% LASER DRIVERS (Serial/COM Ports)
% To find the correct port: Open Windows 'Device Manager' -> 'Ports (COM & LPT)'.
LD1_PORT = 'COMx'; % Update Serial Port (Check Device Manager)
LD2_PORT = 'COMy'; % Update Serial Port

% SPECTRUM ANALYZER (VISA Resource String)
% Format: 'TCPIP0::[IP_ADDRESS]::inst0::INSTR'
% To find the IP: On the R&S device, go to [Setup] -> [Interface Settings].
RS_FPL1007_VISA_ADDRESS = 'TCPIP0::<IP_ADDRESS>::inst0::INSTR'; % Update IP (e.g., 192.168.1.100)

% --- FOLDER MANAGEMENT ---
% Define the main folder name for this experiment
dirName = 'peak_search_pair_2_3_approx'; 
% Append timestamp to create a unique folder for this run
dirFullName = strcat(dirName, '_', datestr(now, 'yyyymmdd_HHMMSS'));
dataStorageDirectory = '.\Data_Matrix_Scans';

% Create the directory
mkdir(dataStorageDirectory, dirFullName);
fullDirPath = fullfile(dataStorageDirectory, dirFullName);
fprintf('Main data directory: %s\n', fullDirPath);

% Initialize handles
ld_driver1 = []; ld_driver2 = []; RS_FPL1007_SESSION = [];

try
    % =========================================================================
    % % SECTION 2: CONNECTION AND CONFIGURATION
    % =========================================================================
    fprintf('Connecting to devices...\n');
    
    % Connect to Spectrum Analyzer via VISA/LAN
    RS_FPL1007_SESSION = visadev(RS_FPL1007_VISA_ADDRESS);
    
    % Connect to Laser Drivers via Serial Port (USB/COM)
    ld_driver1 = serialport(LD1_PORT, 115200); ld_driver1.Timeout = 10;
    ld_driver2 = serialport(LD2_PORT, 115200); ld_driver2.Timeout = 10;
    fprintf('Devices connected successfully.\n');
    
    fprintf('Reading RFSA configuration...\n');
    % Query current settings from the Spectrum Analyzer to save them later
    write(RS_FPL1007_SESSION, 'DISP:TRAC1:Y:RLEV?');
    RS_FPL1007_params.referenceLevel = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'FREQ:CENT?');
    RS_FPL1007_params.centerFrequency = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'FREQ:SPAN?');
    RS_FPL1007_params.freqSpan = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'BWID:RES?');
    RS_FPL1007_params.resolutionBandwidth = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'BWID:VID?');
    RS_FPL1007_params.videoBandwidth = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'SENS:SWE:TIME?');
    RS_FPL1007_params.sweepTime = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'SWE:POIN?');
    RS_FPL1007_params.sweepPoints = str2double(readline(RS_FPL1007_SESSION));
    fprintf('RFSA configuration retrieved.\n');
    
    % =========================================================================
    % % SECTION 3: TIME ESTIMATION AND MAIN MEASUREMENT LOOPS
    % =========================================================================
    
    % Logic to calculate total runtime
    num_T_steps = numel(T1_sweep_vec);
    num_I_steps = numel(I1_sweep_vec);
    total_measurements = num_T_steps * num_I_steps;
    
    % Estimated time = (Temp Changes * Wait) + (Measurements * (Current Wait + Sweep Time))
    estimated_time_s = num_T_steps * temperatureStablePause + total_measurements * (currentStablePause + RS_FPL1007_params.sweepTime + 1);
    estimated_time_h = estimated_time_s / 3600;
    
    fprintf('\n--- MEASUREMENT PLAN ---\n');
    fprintf('Temperature steps: %d\n', num_T_steps);
    fprintf('Current steps per temp step: %d\n', num_I_steps);
    fprintf('TOTAL MEASUREMENTS: %d\n', total_measurements);
    fprintf(2, 'ESTIMATED DURATION: %.2f hours (%.1f minutes)\n', estimated_time_h, estimated_time_s / 60);
    
    userInput = input('\nDo you want to continue? [Y/N]: ', 's');
    if ~strcmpi(userInput, 'Y'); fprintf('Measurement cancelled.\n'); return; end

    measurement_count = 0;
    fprintf('\nStarting measurements...\n');
    
    % Enable Laser Output (Command 'lason 1')
    write(ld_driver1, 'lason 1\r\n', "char");
    write(ld_driver2, 'lason 1\r\n', "char");
    pause(laserTurnOnPause);
    
    % >>> OUTER LOOP: TEMPERATURE CONTROL <<<
    % Iterates through the temperature setpoints first.
    for temp_idx = 1:num_T_steps
        T1_C = T1_sweep_vec(temp_idx);
        T2_C = T2_sweep_vec(temp_idx);
        R1 = R1_sweep_vec(temp_idx);
        R2 = R2_sweep_vec(temp_idx);
        
        % Create specific subdirectory for this temperature pair
        tempPairDirName = sprintf('T1_%.2fC_T2_%.2fC', T1_C, T2_C);
        tempPairDirPath = fullfile(fullDirPath, tempPairDirName);
        mkdir(tempPairDirPath);

        fprintf('\n========================================================\n');
        fprintf('NEW TEMPERATURE STEP: T1=%.2f C, T2=%.2f C\n', T1_C, T2_C);
        fprintf('Calculated Resistances: R1=%.1f Ohm, R2=%.1f Ohm\n', R1, R2);
        
        % Send temperature (resistance) setpoint to drivers (Command 'rtset')
        write(ld_driver1, sprintf('rtset %.1f\r\n', R1), "char");
        write(ld_driver2, sprintf('rtset %.1f\r\n', R2), "char");
        
        fprintf('Waiting for thermal stabilization (%d seconds)...\n', temperatureStablePause);
        pause(temperatureStablePause);
        
        % >>> INNER LOOP: CURRENT CONTROL <<<
        % Iterates through current setpoints while temperature is constant.
        for current_idx = 1:num_I_steps
            I1 = I1_sweep_vec(current_idx);
            I2 = I2_sweep_vec(current_idx);

            measurement_count = measurement_count + 1;
            fprintf('\n--- Measurement %d/%d (T1=%.2f, I1=%.1f; T2=%.2f, I2=%.1f) ---\n', ...
                measurement_count, total_measurements, T1_C, I1, T2_C, I2);
            
            % Send current setpoint to drivers (Command 'ilaser')
            write(ld_driver1, sprintf('ilaser %.2f\r\n', I1), "char");
            write(ld_driver2, sprintf('ilaser %.2f\r\n', I2), "char");
            pause(currentStablePause);
            
            % --- DATA ACQUISITION ---
            fprintf('Acquiring RF spectrum...\n');
            % Trigger a single sweep on the analyzer
            write(RS_FPL1007_SESSION, 'INIT:CONT OFF; INIT:IMM; *WAI');
            % Retrieve data (Frequency and Power vectors)
            [rf_freq, rf_spec] = RS_RFSA_GetSpectrum(RS_FPL1007_SESSION, RS_FPL1007_params);
            write(RS_FPL1007_SESSION, 'INIT:CONT ON');

            baseFileName = sprintf('T1_%.2fC_I1_%.2fmA_T2_%.2fC_I2_%.2fmA', T1_C, I1, T2_C, I2);
            
            % 1. Plot and save image (.png)
            figure(1); clf;
            plot(rf_freq/1e9, rf_spec, '-b');
            title(sprintf('Meas %d/%d: T1=%.2f,I1=%.1f; T2=%.2f,I2=%.1f', ...
                measurement_count, total_measurements, T1_C, I1, T2_C, I2));
            xlabel('Frequency (GHz)');
            ylabel('Power (dBm)');
            ylim([-115, -84])
            grid on;
            drawnow;
            print(fullfile(tempPairDirPath, [baseFileName, '.png']), '-dpng', '-r300');
            
            % 2. Save full workspace variables (.mat)
            save(fullfile(tempPairDirPath, [baseFileName, '.mat']), 'rf_freq', 'rf_spec', 'T1_C', 'R1', 'I1', 'T2_C', 'R2', 'I2');
            
            % 3. Save raw data points (.txt) for easy import elsewhere
            txtFilePath = fullfile(tempPairDirPath, [baseFileName, '.txt']);
            dataMatrix = [rf_freq(:), rf_spec(:)];
            fileID = fopen(txtFilePath, 'wt');
            fprintf(fileID, 'Frequency (Hz)\tPower (dBm)\n');
            fclose(fileID);
            dlmwrite(txtFilePath, dataMatrix, '-append', 'delimiter', '\t', 'precision', '%.4f');
            
            fprintf('Data saved: %s\n', baseFileName);
        end
    end

    fprintf('\n--- All measurements completed successfully! ---\n');

catch ex
    % Error handling block
    fprintf(2, '\nCRITICAL ERROR: %s\n', getReport(ex));
    fprintf(2, 'Error in file: %s, line: %d\n', ex.stack(1).file, ex.stack(1).line);
end

% =========================================================================
% % SECTION 4: CLEANUP AND SHUTDOWN
% =========================================================================
fprintf('\nCleaning up and closing connections...\n');
% Safely turn off Laser 1
if ~isempty(ld_driver1) && isvalid(ld_driver1)
    write(ld_driver1, 'ilaser 0.0\r\n', "char"); pause(0.2); % Current to 0
    write(ld_driver1, 'lason 0\r\n', "char");    % Disable output
    fprintf('Laser 1 turned OFF.\n');
end
% Safely turn off Laser 2
if ~isempty(ld_driver2) && isvalid(ld_driver2)
    write(ld_driver2, 'ilaser 0.0\r\n', "char"); pause(0.2); % Current to 0
    write(ld_driver2, 'lason 0\r\n', "char");    % Disable output
    fprintf('Laser 2 turned OFF.\n');
end

% Clear workspace objects
clear ld_driver1 ld_driver2 RS_FPL1007_SESSION;

fprintf('Script finished.\n');

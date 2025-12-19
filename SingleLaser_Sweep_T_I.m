% =========================================================================
% SCRIPT: SingleLaser_Sweep_T_I.m
% =========================================================================
% DESCRIPTION:
%   This script executes an automated spectral characterization of a
%   SINGLE tunable laser system using the Rohde & Schwarz FPL1007
%   spectrum analyzer.
%
% OPERATING PRINCIPLE:
%   The program performs a "raster scan" across two domains:
%   Temperature (T) and Current (I).
%     - Outer Loop: Iterates through Temperature steps (Thermal tuning).
%     - Inner Loop: Iterates through Current steps (Fine tuning).
%
% HARDWARE CONFIGURATION:
%   1. Spectrum Analyzer: R&S FPL1007 (Interface: VISA/LAN).
%   2. Laser Driver: 1x Custom Driver (Interface: Serial/COM).
%
% DATA OUTPUT:
%   For each measurement point, the following files are generated:
%     - .MAT file: Workspace variables (frequency, power, setpoints).
%     - .TXT file: Raw data points (suitable for Origin/Excel import).
%     - .PNG file: Real-time spectrum plot.
%   Files are organized in a directory structure:
%   ./Data_Single_Scans/[Timestamp]/[Temp_Folder]/[Filename]
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear all; close all; clc;

% Clean up any existing instrument connections to avoid conflicts
% This prevents "Port is unavailable" errors when restarting the script.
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

% >>> TEMPERATURE SWEEP VECTOR <<<
% Define the sequence of temperature points.
% The script will stabilize at each of these temperatures before scanning current.
T_sweep_vec = [25]; 

% >>> CURRENT SWEEP VECTOR <<<
% Define the sequence of current points.
% Syntax: [Start_Value : Step_Size : End_Value]
% Example: 50mA to 470mA with 1mA step.
I_sweep_vec = [50:1:470];

% Automatic conversion: Transform target Temp (°C) to Resistance (kOhm/Ohm)
% The laser driver expects resistance values, not degrees Celsius.
R_sweep_vec = tempToResistance(T_sweep_vec);
fprintf('Temperature -> Resistance conversion completed.\n');

% --- TIMING SETTINGS (Wait times) ---
laserTurnOnPause = 2;        % Time to wait after enabling the laser output
temperatureStablePause = 60; % Time to wait for thermal equilibrium (shorter for 1 laser)
currentStablePause = 1;      % Time to wait for current stabilization

% --- HARDWARE CONNECTION SETTINGS ---
% CRITICAL: Verify these addresses before every measurement session!

% LASER DRIVER (Serial/COM Port)
% To find the correct port: Open Windows 'Device Manager' -> 'Ports (COM & LPT)'.
LD_PORT = 'COMx'; % Update Serial Port (Check Device Manager)

% SPECTRUM ANALYZER (VISA Resource String)
% Format: 'TCPIP0::[IP_ADDRESS]::inst0::INSTR'
% To find the IP: On the R&S device, go to [Setup] -> [Interface Settings].
RS_FPL1007_VISA_ADDRESS = 'TCPIP0::<IP_ADDRESS>::inst0::INSTR'; % Update IP (e.g., 192.168.x.x)

% --- FOLDER MANAGEMENT ---
% Define the main folder name for this experiment
dirName = 'single_laser_scan_wide'; 
% Append timestamp to create a unique folder for this run
dirFullName = strcat(dirName, '_', datestr(now, 'yyyymmdd_HHMMSS'));
dataStorageDirectory = '.\Data_Single_Scans';

% Create the directory structure
mkdir(dataStorageDirectory, dirFullName);
fullDirPath = fullfile(dataStorageDirectory, dirFullName);
fprintf('Main data directory: %s\n', fullDirPath);

% Initialize handles
ld_driver = []; RS_FPL1007_SESSION = [];

try
    % =========================================================================
    % % SECTION 2: CONNECTION AND CONFIGURATION
    % =========================================================================
    fprintf('Connecting to devices...\n');
    
    % Connect to Spectrum Analyzer via VISA/LAN
    RS_FPL1007_SESSION = visadev(RS_FPL1007_VISA_ADDRESS);
    
    % Connect to Laser Driver via Serial Port (USB/COM)
    ld_driver = serialport(LD_PORT, 115200); 
    ld_driver.Timeout = 10;
    
    fprintf('Devices connected successfully.\n');
    
    fprintf('Reading RFSA configuration...\n');
    % Query current settings from the Spectrum Analyzer to save them later
    % This ensures the data file contains info about Resolution BW, Sweep Time, etc.
    write(RS_FPL1007_SESSION, 'DISP:TRAC1:Y:RLEV?');
    RS_FPL1007_params.referenceLevel = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'FREQ:CENT?');
    RS_FPL1007_params.centerFrequency = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'FREQ:SPAN?');
    RS_FPL1007_params.freqSpan = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'SENS:SWE:TIME?');
    RS_FPL1007_params.sweepTime = str2double(readline(RS_FPL1007_SESSION));
    fprintf('RFSA configuration retrieved.\n');
    
    % =========================================================================
    % % SECTION 3: TIME ESTIMATION AND MAIN MEASUREMENT LOOPS
    % =========================================================================
    
    % Calculate the total number of points to measure
    num_T_steps = numel(T_sweep_vec);
    num_I_steps = numel(I_sweep_vec);
    total_measurements = num_T_steps * num_I_steps;
    
    % Estimate total duration:
    % Time = (Temp Changes * Wait) + (Measurements * (Current Wait + Sweep Time + Overhead))
    estimated_time_s = num_T_steps * temperatureStablePause + total_measurements * (currentStablePause + RS_FPL1007_params.sweepTime + 1.5);
    estimated_time_h = estimated_time_s / 3600;
    
    fprintf('\n--- MEASUREMENT PLAN (SINGLE LASER) ---\n');
    fprintf('Temperature steps: %d\n', num_T_steps);
    fprintf('Current steps per temp step: %d\n', num_I_steps);
    fprintf('TOTAL MEASUREMENTS: %d\n', total_measurements);
    fprintf(2, 'ESTIMATED DURATION: %.2f hours (%.1f minutes)\n', estimated_time_h, estimated_time_s / 60);
    
    userInput = input('\nDo you want to continue? [Y/N]: ', 's');
    if ~strcmpi(userInput, 'Y'); fprintf('Measurement cancelled.\n'); return; end

    measurement_count = 0;
    fprintf('\nStarting measurements...\n');
    
    % Enable Laser Output (Command 'lason 1')
    write(ld_driver, 'lason 1\r\n', "char");
    pause(laserTurnOnPause);
    
    % >>> OUTER LOOP: TEMPERATURE CONTROL <<<
    % Iterates through the temperature setpoints first.
    for temp_idx = 1:num_T_steps
        T_C = T_sweep_vec(temp_idx);
        R_val = R_sweep_vec(temp_idx);
        
        % Create specific subdirectory for this temperature
        tempDirName = sprintf('T_%.2fC', T_C);
        tempDirPath = fullfile(fullDirPath, tempDirName);
        mkdir(tempDirPath);

        fprintf('\n========================================================\n');
        fprintf('NEW TEMPERATURE STEP: T=%.2f C (R=%.1f Ohm)\n', T_C, R_val);
        
        % Send temperature (resistance) setpoint to driver (Command 'rtset')
        write(ld_driver, sprintf('rtset %.1f\r\n', R_val), "char");
        
        fprintf('Waiting for thermal stabilization (%d seconds)...\n', temperatureStablePause);
        pause(temperatureStablePause);
        
        % >>> INNER LOOP: CURRENT CONTROL <<<
        % Iterates through current setpoints while temperature is constant.
        for current_idx = 1:num_I_steps
            I_val = I_sweep_vec(current_idx);

            measurement_count = measurement_count + 1;
            fprintf('\n--- Measurement %d/%d (T=%.2f, I=%.1f) ---\n', ...
                measurement_count, total_measurements, T_C, I_val);
            
            % Send current setpoint to driver (Command 'ilaser')
            write(ld_driver, sprintf('ilaser %.2f\r\n', I_val), "char");
            pause(currentStablePause);
            
            % --- DATA ACQUISITION ---
            fprintf('Acquiring RF spectrum...\n');
            % Trigger a single sweep on the analyzer (*WAI waits for it to finish)
            write(RS_FPL1007_SESSION, 'INIT:CONT OFF; INIT:IMM; *WAI');
            % Retrieve data (Frequency and Power vectors) using helper function
            [rf_freq, rf_spec] = RS_RFSA_GetSpectrum(RS_FPL1007_SESSION, RS_FPL1007_params);
            write(RS_FPL1007_SESSION, 'INIT:CONT ON');

            % Generate filename for this specific point
            baseFileName = sprintf('T_%.2fC_I_%.2fmA', T_C, I_val);
            
            % 1. Plot and save image (.png)
            figure(1); clf;
            plot(rf_freq/1e9, rf_spec, '-b');
            title(sprintf('Meas %d/%d: T=%.2f C, I=%.1f mA', ...
                measurement_count, total_measurements, T_C, I_val));
            xlabel('Frequency (GHz)');
            ylabel('Power (dBm)');
            grid on;
            drawnow;
            print(fullfile(tempDirPath, [baseFileName, '.png']), '-dpng', '-r300');
            
            % 2. Save full workspace variables (.mat)
            save(fullfile(tempDirPath, [baseFileName, '.mat']), 'rf_freq', 'rf_spec', 'T_C', 'R_val', 'I_val');
            
            % 3. Save raw data points (.txt) for easy import elsewhere
            txtFilePath = fullfile(tempDirPath, [baseFileName, '.txt']);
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
    if ~isempty(ex.stack)
        fprintf(2, 'Error in file: %s, line: %d\n', ex.stack(1).file, ex.stack(1).line);
    end
end

% =========================================================================
% % SECTION 4: CLEANUP AND SHUTDOWN
% =========================================================================
fprintf('\nCleaning up and closing connections...\n');
% Safely turn off the laser
if ~isempty(ld_driver) && isvalid(ld_driver)
    write(ld_driver, 'ilaser 0.0\r\n', "char"); pause(0.2); % Current to 0
    write(ld_driver, 'lason 0\r\n', "char");    % Disable output
    fprintf('Laser turned OFF.\n');
end

% Clear workspace objects
clear ld_driver RS_FPL1007_SESSION;
fprintf('Script finished.\n');


% -------------------------------------------------------------------------
% Helper Function (Must stay at the end of the file)
% -------------------------------------------------------------------------
function [freq, spec] = RS_RFSA_GetSpectrum(visaObj, params)
    % Basic implementation to fetch trace data from R&S FPL1007
    write(visaObj, 'FORM ASC');      % Set data format to ASCII
    write(visaObj, 'TRAC? TRACE1');  % Request Trace 1 data
    rawData = readline(visaObj);
    spec = str2num(rawData); %#ok<ST2NM> % Convert string to numbers
    
    % Generate frequency vector based on center freq and span
    fStart = params.centerFrequency - params.freqSpan/2;
    fStop = params.centerFrequency + params.freqSpan/2;
    freq = linspace(fStart, fStop, length(spec));

end

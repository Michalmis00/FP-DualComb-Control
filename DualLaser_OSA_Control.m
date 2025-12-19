% =========================================================================
% SCRIPT: DualLaser_OSA_Control.m
% =========================================================================
% DESCRIPTION:
%   Performs a synchronized, counter-directional optical spectral scan 
%   of two tunable lasers using a Yokogawa Optical Spectrum Analyzer (OSA).
%
% OPERATING PRINCIPLE:
%   1.  Uses Thermistor Calibration coefficients to convert Target Temp 
%       into precise Resistance values (Ohms).
%   2.  Executes a "Counter-Directional Vector Scan":
%       - Laser 1: Temp & Current INCREASE (Low -> High).
%       - Laser 2: Temp & Current DECREASE (High -> Low).
%   3.  Acquires the combined optical spectrum at each step to observe
%       dual-comb interactions or beat notes.
%
% HARDWARE CONFIGURATION:
%   1. Optical Spectrum Analyzer: Yokogawa (Interface: TCP/IP).
%   2. Laser Drivers: 2x Koheron CTL200 (Interface: Serial/COM).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-16
% =========================================================================

clear all; close all; clc;

% Clean up previous connections to avoid "Port Busy" errors
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: CONFIGURATION & CALIBRATION
% =========================================================================

% --- THERMISTOR CALIBRATION (R-T) ---
% Coefficients derived from 'Thermistor_Calibration.m'.
% These ensure that "25C" is physically accurate.
CAL_A = -0.002091; % Slope (C/Ohm)
CAL_B = 46.2244;   % Intercept (C)

% Function: Convert Temp (C) -> Resistance (Ohms)
% The driver command 'rtset' expects resistance in Ohms.
tempToResistance = @(T) (T - CAL_B) / CAL_A; 

% --- SWEEP VECTORS (Counter-Directional) ---
% This strategy maximizes the tuning range difference between the two combs.

% Temperature Vectors [C]
T1_sweep_vec = [16:2:30];  % Laser 1: Heats up (16 -> 30)
T2_sweep_vec = [30:-2:16]; % Laser 2: Cools down (30 -> 16)

% Current Vectors [mA]
I1_sweep_vec = [50:1:450];   % Laser 1: Current increases
I2_sweep_vec = [450:-1:50];  % Laser 2: Current decreases

% Safety Check: Vectors must be paired correctly
assert(numel(T1_sweep_vec) == numel(T2_sweep_vec), 'Temperature vectors must have equal length!');
assert(numel(I1_sweep_vec) == numel(I2_sweep_vec), 'Current vectors must have equal length!');

% Pre-calculate Resistance Targets for the entire loop
R1_sweep_vec = tempToResistance(T1_sweep_vec);
R2_sweep_vec = tempToResistance(T2_sweep_vec);
fprintf('Calibration: Temperature -> Resistance conversion completed.\n');

% --- TIMING ---
% Crucial for thermal stability and accurate spectrum capture.
laserTurnOnPause = 2;        % Wait time after enabling output [s]
temperatureStablePause = 60; % Thermal mass is large, needs long wait [s]
currentStablePause = 2;      % Current settles quickly [s]

% --- HARDWARE ADDRESSES ---
LD1_PORT = 'COMx'; % Update Serial Port for Laser Driver 1 (Check Device Manager)
LD2_PORT = 'COMy'; % Update Serial Port for Laser Driver 2
OSA_IP = '<OSA_IP_ADDRESS>'; % Update with your Yokogawa IP (e.g., 192.168.1.100)
OSA_SOCKET_PORT = 10001;
OSA_TRACE = 'A';   % Active trace

% --- FOLDER MANAGEMENT ---
dirName = 'Dual_Laser_OSA_CounterSweep';
dirFullName = strcat(dirName, '_', datestr(now, 'yyyymmdd_HHMMSS'));
dataStorageDirectory = '.\Data_Synchronized_OSA';

mkdir(dataStorageDirectory, dirFullName);
fullDirPath = fullfile(dataStorageDirectory, dirFullName);
fprintf('Data Directory: %s\n', fullDirPath);

% Initialize handles
ld_driver1 = []; ld_driver2 = []; OSA_TCP_HANDLE = [];

try
    % =====================================================================
    % % SECTION 2: CONNECTION & SETUP
    % =====================================================================
    fprintf('Connecting to devices...\n');
    
    % 1. Connect Laser Drivers (Serial)
    ld_driver1 = serialport(LD1_PORT, 115200, 'Timeout', 10);
    ld_driver2 = serialport(LD2_PORT, 115200, 'Timeout', 10);
    fprintf('Laser Drivers Connected.\n');
    
    % 2. Connect OSA (TCP/IP)
    OSA_TCP_HANDLE = OSA_Initialize(OSA_IP, OSA_SOCKET_PORT);
    fprintf('OSA Connected.\n');
    
    % 3. Retrieve OSA Settings
    % Read metadata to save with measurement files
    fprintf('Reading OSA configuration...\n');
    writeline(OSA_TCP_HANDLE, ':DISPLAY:TRACE:Y1:RLEVEL?');
    OSA_params.referenceLevel = str2double(readline(OSA_TCP_HANDLE));
    
    writeline(OSA_TCP_HANDLE, ':sens:wav:cent?');
    OSA_params.centerWavelength = 1e9 * str2double(readline(OSA_TCP_HANDLE));
    
    writeline(OSA_TCP_HANDLE, ':sens:wav:span?');
    OSA_params.span = 1e9 * str2double(readline(OSA_TCP_HANDLE));
    
    writeline(OSA_TCP_HANDLE, ':SENSE:BANDWIDTH:RESOLUTION?');
    OSA_params.resolution = 1e9 * str2double(readline(OSA_TCP_HANDLE));
    fprintf('OSA Config Retrieved.\n');
    
    % =====================================================================
    % % SECTION 3: MEASUREMENT LOOPS
    % =====================================================================
    
    num_T_steps = numel(T1_sweep_vec);
    num_I_steps = numel(I1_sweep_vec);
    total_measurements = num_T_steps * num_I_steps;
    
    % Calculate estimated time based on pause durations
    est_time_s = num_T_steps * temperatureStablePause + total_measurements * (currentStablePause + 2);
    fprintf('\n--- MEASUREMENT PLAN ---\n');
    fprintf('Temp Steps: %d | Current Steps: %d\n', num_T_steps, num_I_steps);
    fprintf('Total Points: %d\n', total_measurements);
    fprintf('Est. Duration: %.1f minutes\n', est_time_s/60);
    
    userInput = input('Start measurement? [Y/N]: ', 's');
    if ~strcmpi(userInput, 'Y'), return; end

    measurement_count = 0;
    
    % --- INITIAL SETUP ---
    fprintf('\nSetting initial temperatures...\n');
    write(ld_driver1, sprintf('rtset %.1f\r\n', R1_sweep_vec(1)), "char");
    write(ld_driver2, sprintf('rtset %.1f\r\n', R2_sweep_vec(1)), "char");
    
    fprintf('Turning Lasers ON...\n');
    write(ld_driver1, 'lason 1\r\n', "char");
    write(ld_driver2, 'lason 1\r\n', "char");
    pause(laserTurnOnPause);
    
    % --- OUTER LOOP: TEMPERATURE CONTROL ---
    for temp_idx = 1:num_T_steps
        T1_C = T1_sweep_vec(temp_idx);
        T2_C = T2_sweep_vec(temp_idx);
        R1 = R1_sweep_vec(temp_idx);
        R2 = R2_sweep_vec(temp_idx);
        
        % Create Folder for this specific Temperature Pair
        tempPairDirName = sprintf('T1_%.2fC_T2_%.2fC', T1_C, T2_C);
        tempPairDirPath = fullfile(fullDirPath, tempPairDirName);
        mkdir(tempPairDirPath);

        fprintf('\n[STEP %d/%d] TEMP: T1=%.2f C (%.0f Ohm) | T2=%.2f C (%.0f Ohm)\n', ...
            temp_idx, num_T_steps, T1_C, R1, T2_C, R2);
        
        % Send temperature commands
        write(ld_driver1, sprintf('rtset %.1f\r\n', R1), "char");
        write(ld_driver2, sprintf('rtset %.1f\r\n', R2), "char");
        
        % WAIT for thermal equilibrium
        fprintf('Stabilizing temperature (%d s)...\n', temperatureStablePause);
        pause(temperatureStablePause);
        
        % --- INNER LOOP: CURRENT CONTROL ---
        for current_idx = 1:num_I_steps
            I1 = I1_sweep_vec(current_idx);
            I2 = I2_sweep_vec(current_idx);

            measurement_count = measurement_count + 1;
            fprintf('  > Meas %d/%d: I1=%.1f mA | I2=%.1f mA\n', ...
                measurement_count, total_measurements, I1, I2);
            
            % Set Current for both lasers simultaneously
            write(ld_driver1, sprintf('ilaser %.2f\r\n', I1), "char");
            write(ld_driver2, sprintf('ilaser %.2f\r\n', I2), "char");
            pause(currentStablePause);
            
            % --- ACQUISITION ---
            fprintf('    Acquiring Optical Spectrum...\n');
            % Execute sweep and download data from OSA
            [lam, opt_spec] = OSA_GetSpectrum(OSA_TCP_HANDLE, OSA_TRACE);
            
            % Filename
            baseFileName = sprintf('T1_%.2fC_I1_%.1fmA_T2_%.2fC_I2_%.1fmA', T1_C, I1, T2_C, I2);
            
            % 1. Plot (Real-time feedback)
            figure(1); clf;
            plot(lam, opt_spec, '-b', 'LineWidth', 1.0);
            title(sprintf('Meas %d: T1=%.1f/I1=%.1f | T2=%.1f/I2=%.1f', ...
                measurement_count, T1_C, I1, T2_C, I2));
            xlabel('Wavelength (nm)'); ylabel('Power (dBm)');
            grid on; drawnow;
            
            % 2. Save Plot image
            print(fullfile(tempPairDirPath, [baseFileName, '.png']), '-dpng', '-r300');
            
            % 3. Save Raw Data (.mat)
            save(fullfile(tempPairDirPath, [baseFileName, '.mat']), ...
                'lam', 'opt_spec', 'T1_C', 'R1', 'I1', 'T2_C', 'R2', 'I2', 'OSA_params');
            
            % 4. Save Export Data (.txt)
            txtFile = fullfile(tempPairDirPath, [baseFileName, '.txt']);
            fileID = fopen(txtFile, 'wt');
            fprintf(fileID, 'Wavelength (nm)\tPower (dBm)\n');
            fclose(fileID);
            dlmwrite(txtFile, [lam(:), opt_spec(:)], '-append', 'delimiter', '\t', 'precision', '%.4f');
            
            fprintf('    Saved.\n');
        end
    end

    fprintf('\n--- Measurement Complete ---\n');

catch ex
    fprintf('\nCRITICAL ERROR: %s\n', getReport(ex));
end

% =========================================================================
% % SECTION 4: CLEANUP AND SHUTDOWN
% =========================================================================
fprintf('\nSystem Shutdown...\n');

if ~isempty(ld_driver1) && isvalid(ld_driver1)
    write(ld_driver1, 'ilaser 0.0\r\n', "char"); pause(0.2); % Current 0
    write(ld_driver1, 'lason 0\r\n', "char");    % Disable Output
    fprintf('Laser 1 OFF.\n');
end

if ~isempty(ld_driver2) && isvalid(ld_driver2)
    write(ld_driver2, 'ilaser 0.0\r\n', "char"); pause(0.2); % Current 0
    write(ld_driver2, 'lason 0\r\n', "char");    % Disable Output
    fprintf('Laser 2 OFF.\n');
end

if ~isempty(OSA_TCP_HANDLE)
    writeline(OSA_TCP_HANDLE, 'CLOSE');
    fprintf('OSA Disconnected.\n');
end


clear all;

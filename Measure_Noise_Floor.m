% =========================================================================
% SCRIPT: Measure_Noise_Floor.m
% =========================================================================
% DESCRIPTION:
%   Automated script to measure the "Noise Floor" (Background Noise) 
%   of the experimental setup.
%
% OPERATING PRINCIPLE:
%   1. Connects to the Spectrum Analyzer and both Laser Drivers.
%   2. Turns OFF the current (0 mA) for both lasers to ensure no optical signal.
%   3. Sets the temperature to a reference value (e.g., 22.5 C).
%   4. Acquires the RF spectrum (which now represents only the electronic/thermal noise).
%   5. Saves the data for later subtraction or SNR calculation.
%
% HARDWARE CONFIGURATION:
%   1. Spectrum Analyzer: R&S FPL1007 (Interface: VISA/LAN).
%   2. Laser Drivers: 2x Custom Drivers (Interface: Serial/COM).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear all; close all; clc;

% Clean up previous connections
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: MEASUREMENT SETTINGS
% =========================================================================

% --- CALIBRATION COEFFICIENTS (R-T) ---
CAL_A = -0.002091; % C/Ohm
CAL_B = 46.2244;   % C
tempToResistance = @(T) (T - CAL_B) / CAL_A;

% --- MEASUREMENT PARAMETERS ---
% We set a standard temperature, but CURRENT IS ZERO.
Target_Temp_C = 22.5; 
Target_Current_mA = 0; % Ensure lasers are OFF

% Convert to resistance
Target_Resistance = tempToResistance(Target_Temp_C);

% --- TIMING ---
laserTurnOnPause = 2;         
temperatureStablePause = 120; % Wait for temp stability even if current is 0
acquisition_time = 19;        % Long integration time for noise measurement

% --- HARDWARE ADDRESSES ---
LD1_PORT = 'COMx'; % Update Serial Port for Laser 1
LD2_PORT = 'COMy'; % Update Serial Port for Laser 2
RS_FPL1007_VISA_ADDRESS = 'TCPIP0::<IP_ADDRESS>::inst0::INSTR'; % Update IP (e.g., 192.168.1.100)

% --- FOLDER MANAGEMENT ---
dirName = 'Noise_Floor_Measurement'; 
dirFullName = strcat(dirName, '_', datestr(now, 'yyyymmdd_HHMMSS'));
dataStorageDirectory = '.\Data_Noise_Floor';

mkdir(dataStorageDirectory, dirFullName);
fullDirPath = fullfile(dataStorageDirectory, dirFullName);
fprintf('Data Directory: %s\n', fullDirPath);

% Initialize handles
ld_driver1 = []; ld_driver2 = []; RS_FPL1007_SESSION = [];

try
    % =========================================================================
    % % SECTION 2: CONNECTION
    % =========================================================================
    fprintf('Connecting to devices...\n');
    RS_FPL1007_SESSION = visadev(RS_FPL1007_VISA_ADDRESS);
    ld_driver1 = serialport(LD1_PORT, 115200, 'Timeout', 10);
    ld_driver2 = serialport(LD2_PORT, 115200, 'Timeout', 10);
    fprintf('Devices connected.\n');
    
    % Get Analyzer Settings
    fprintf('Reading RFSA configuration...\n');
    write(RS_FPL1007_SESSION, 'DISP:TRAC1:Y:RLEV?');
    RS_FPL1007_params.referenceLevel = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'FREQ:CENT?');
    RS_FPL1007_params.centerFrequency = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'FREQ:SPAN?');
    RS_FPL1007_params.freqSpan = str2double(readline(RS_FPL1007_SESSION));
    write(RS_FPL1007_SESSION, 'SENS:SWE:TIME?');
    RS_FPL1007_params.sweepTime = str2double(readline(RS_FPL1007_SESSION));
    fprintf('Configuration retrieved.\n');
    
    % =========================================================================
    % % SECTION 3: MEASUREMENT LOOP
    % =========================================================================
    
    fprintf('\n--- STARTING NOISE FLOOR MEASUREMENT ---\n');
    
    % 1. Turn ON controllers (but set current to 0 later)
    write(ld_driver1, 'lason 1\r\n', "char");
    write(ld_driver2, 'lason 1\r\n', "char");
    pause(laserTurnOnPause);
    
    % 2. Set Temperature
    fprintf('Setting Temperature to %.1f C (R=%.1f Ohm)...\n', Target_Temp_C, Target_Resistance);
    write(ld_driver1, sprintf('rtset %.1f\r\n', Target_Resistance), "char");
    write(ld_driver2, sprintf('rtset %.1f\r\n', Target_Resistance), "char");
    
    fprintf('Waiting for thermal stabilization (%d sec)...\n', temperatureStablePause);
    pause(temperatureStablePause);
    
    % 3. Set Current to ZERO (Critical for Noise Floor)
    fprintf('Setting Injection Current to %.1f mA (OFF)...\n', Target_Current_mA);
    write(ld_driver1, sprintf('ilaser %.2f\r\n', Target_Current_mA), "char");
    write(ld_driver2, sprintf('ilaser %.2f\r\n', Target_Current_mA), "char");
    
    fprintf('Waiting %d sec before acquisition...\n', acquisition_time);
    pause(acquisition_time);
    
    % 4. Acquire Data
    fprintf('Acquiring Noise Spectrum...\n');
    write(RS_FPL1007_SESSION, 'INIT:CONT OFF; INIT:IMM; *WAI');
    [rf_freq, rf_spec] = RS_RFSA_GetSpectrum(RS_FPL1007_SESSION, RS_FPL1007_params);
    write(RS_FPL1007_SESSION, 'INIT:CONT ON');

    % 5. Save and Plot
    baseFileName = sprintf('NoiseFloor_T%.1fC', Target_Temp_C);
    
    figure(1); clf;
    plot(rf_freq/1e9, rf_spec, '-k'); % Black line for noise
    title(sprintf('Noise Floor Measurement (Lasers OFF, T=%.1fC)', Target_Temp_C));
    xlabel('Frequency (GHz)');
    ylabel('Power (dBm)');
    grid on;
    drawnow;
    
    print(fullfile(fullDirPath, [baseFileName, '.png']), '-dpng', '-r300');
    save(fullfile(fullDirPath, [baseFileName, '.mat']), 'rf_freq', 'rf_spec', 'Target_Temp_C', 'Target_Resistance');
    
    % Save TXT
    txtFilePath = fullfile(fullDirPath, [baseFileName, '.txt']);
    fileID = fopen(txtFilePath, 'wt');
    fprintf(fileID, 'Frequency (Hz)\tPower (dBm)\n');
    fclose(fileID);
    dlmwrite(txtFilePath, [rf_freq(:), rf_spec(:)], '-append', 'delimiter', '\t', 'precision', '%.4f');
    
    fprintf('Data saved successfully: %s\n', baseFileName);

catch ex
    fprintf(2, '\nCRITICAL ERROR: %s\n', getReport(ex));
end

% =========================================================================
% % SECTION 4: CLEANUP
% =========================================================================
fprintf('\nCleaning up connections...\n');
if ~isempty(ld_driver1) && isvalid(ld_driver1)
    write(ld_driver1, 'ilaser 0.0\r\n', "char"); pause(0.2);
    write(ld_driver1, 'lason 0\r\n', "char");
end
if ~isempty(ld_driver2) && isvalid(ld_driver2)
    write(ld_driver2, 'ilaser 0.0\r\n', "char"); pause(0.2);
    write(ld_driver2, 'lason 0\r\n', "char");
end

clear ld_driver1 ld_driver2 RS_FPL1007_SESSION;

fprintf('Script finished.\n');

% =========================================================================
% SCRIPT: SingleLaser_OSA_Control.m
% =========================================================================
% DESCRIPTION:
%   Performs automated optical spectral characterization of a SINGLE tunable 
%   laser using a Yokogawa Optical Spectrum Analyzer (OSA).
%
% OPERATING PRINCIPLE:
%   1.  Calculates target Thermistor Resistance for each Temperature point
%       using calibration coefficients (R-T curve).
%   2.  Executes a "Raster Scan":
%       - Outer Loop: Sets Temperature and waits for thermal equilibrium.
%       - Inner Loop: Sweeps Injection Current step-by-step.
%   3.  Acquires the optical spectrum (Wavelength vs Power) at each step.
%   4.  Saves data in multiple formats (.mat, .txt, .png).
%
% HARDWARE CONFIGURATION:
%   1. Optical Spectrum Analyzer: Yokogawa (Interface: TCP/IP).
%   2. Laser Driver: 1x Koheron CTL200 (Interface: Serial/COM).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear all; close all; clc;

% Clean up previous connections to avoid "Port Busy" errors
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: CONFIGURATION & CALIBRATION
% =========================================================================

% --- THERMISTOR CALIBRATION (R-T) ---
% These coefficients translate your desired Temperature (C) into the 
% Resistance (Ohms) that the hardware actually understands.
% Derived from 'Thermistor_Calibration.m'.
CAL_A = -0.002091; % Slope (C/Ohm)
CAL_B = 46.2244;   % Intercept (C)

% Function handle for easy conversion: R = (T - b) / a
tempToResistance = @(T) (T - CAL_B) / CAL_A; 

% --- SWEEP VECTORS ---
% Define the range of the experiment.
T_sweep_vec = [16:1:30]; % Temperature from 16C to 30C in 1C steps
I_sweep_vec = [60:5:400]; % Current from 60mA to 400mA in 5mA steps

% Pre-calculate the resistance targets for the entire loop
R_sweep_vec = tempToResistance(T_sweep_vec);
fprintf('Calibration: Temperature -> Resistance conversion completed.\n');

% --- TIMING ---
% Crucial for measurement accuracy. Lasers need time to settle.
laserTurnOnPause = 2;         % Wait time after enabling output [s]
temperatureStablePause = 180; % Thermal mass is large, needs long wait [s]
currentStablePause = 0.5;     % Current settles quickly [s]

% --- HARDWARE ADDRESSES ---
LD_PORT = 'COMx';          % Update Serial Port (Check Device Manager)
OSA_IP = '<OSA_IP_ADDRESS>'; % Update with your Yokogawa IP (e.g., 192.168.1.100)
OSA_SOCKET_PORT = 10001;   % Standard port for OSA communication
OSA_TRACE = 'A';           % Which trace to read (A, B, C...)

% --- FOLDER MANAGEMENT ---
dirName = 'Single_Laser_OSA_Characterization';
dirFullName = strcat(dirName, '_', datestr(now, 'yyyymmdd_HHMMSS'));
dataStorageDirectory = '.\Data_Combined_OSA';

% Create the main directory for this session
mkdir(dataStorageDirectory, dirFullName);
fullDirPath = fullfile(dataStorageDirectory, dirFullName);
fprintf('Data Directory: %s\n', fullDirPath);

% Initialize handles
ld_driver = []; OSA_TCP_HANDLE = [];

try
    % =====================================================================
    % % SECTION 2: CONNECTION & SETUP
    % =====================================================================
    fprintf('Connecting to devices...\n');
    
    % 1. Connect to Laser Driver (Serial)
    fprintf('Connecting to Laser Driver (%s)...\n', LD_PORT);
    ld_driver = serialport(LD_PORT, 115200, 'Timeout', 10);
    
    % Check connection by asking for firmware version
    write(ld_driver, sprintf('version\r\n'), "char");
    pause(0.1); readline(ld_driver); % Read back the echo
    fprintf('  > Driver Connected: %s\n', strtrim(readline(ld_driver)));

    % 2. Connect to OSA (TCP/IP)
    fprintf('Connecting to OSA (%s)...\n', OSA_IP);
    OSA_TCP_HANDLE = OSA_Initialize(OSA_IP, OSA_SOCKET_PORT);
    fprintf('  > OSA Connected.\n');
    
    % 3. Retrieve OSA Settings
    % We read these to save them in the metadata file (info.txt)
    fprintf('Reading OSA configuration...\n');
    writeline(OSA_TCP_HANDLE, ':DISPLAY:TRACE:Y1:RLEVEL?');
    OSA_params.referenceLevel = str2double(readline(OSA_TCP_HANDLE));
    
    writeline(OSA_TCP_HANDLE, ':sens:wav:cent?');
    OSA_params.centerWavelength = 1e9 * str2double(readline(OSA_TCP_HANDLE));
    
    writeline(OSA_TCP_HANDLE, ':sens:wav:span?');
    OSA_params.span = 1e9 * str2double(readline(OSA_TCP_HANDLE));
    
    writeline(OSA_TCP_HANDLE, ':SENSE:BANDWIDTH:RESOLUTION?');
    OSA_params.resolution = 1e9 * str2double(readline(OSA_TCP_HANDLE));
    
    % 4. Save Info File
    % Creates a text file with all experiment parameters for future reference.
    infoFilePath = fullfile(fullDirPath, 'info.txt');
    fileID = fopen(infoFilePath, 'wt');
    fprintf(fileID, 'Single Laser OSA Measurement Log\n');
    fprintf(fileID, '--------------------------------\n');
    fprintf(fileID, 'Laser Port: %s\nOSA IP: %s\n', LD_PORT, OSA_IP);
    fprintf(fileID, 'Center WL: %.3f nm | Span: %.3f nm\n', OSA_params.centerWavelength, OSA_params.span);
    fprintf(fileID, 'Res: %.3f nm | Ref Lvl: %.2f dBm\n', OSA_params.resolution, OSA_params.referenceLevel);
    fprintf(fileID, '\nCurrent Steps: %s mA\n', mat2str(I_sweep_vec));
    fprintf(fileID, 'Temp Steps:    %s C\n', mat2str(T_sweep_vec));
    fclose(fileID);

    % =====================================================================
    % % SECTION 3: MEASUREMENT LOOPS
    % =====================================================================
    
    fprintf('\nTurning Laser ON...\n');
    write(ld_driver, sprintf('lason 1\r\n'), "char");
    pause(laserTurnOnPause);
    
    % --- OUTER LOOP: TEMPERATURE CONTROL ---
    for t = 1:numel(T_sweep_vec)
        current_temp = T_sweep_vec(t);
        current_res = R_sweep_vec(t);
        
        fprintf('\n[STEP %d/%d] Setting Temp: %.2f C (Target R: %.2f Ohm)\n', ...
            t, numel(T_sweep_vec), current_temp, current_res);

        % Create a sub-folder for this specific temperature
        tempDirName = sprintf('Temp_%.1fC', current_temp);
        tempDirPath = fullfile(fullDirPath, tempDirName);
        mkdir(tempDirPath);
        
        % Send temperature command to hardware ('rtset' = Set Resistance Target)
        write(ld_driver, sprintf('rtset %.2f\r\n', current_res), "char");
        
        % WAIT for the TEC (Thermo-Electric Cooler) to stabilize
        fprintf('Stabilizing temperature (%d s)...\n', temperatureStablePause);
        pause(temperatureStablePause);

        % --- INNER LOOP: CURRENT CONTROL ---
        for i = 1:numel(I_sweep_vec)
            current_mA = I_sweep_vec(i);
            fprintf('  > Measuring Current: %.2f mA\n', current_mA);

            % Set Laser Current ('ilaser')
            write(ld_driver, sprintf('ilaser %.2f\r\n', current_mA), "char");
            pause(currentStablePause);

            % --- DATA ACQUISITION ---
            fprintf('    Acquiring Spectrum...\n');
            % Execute sweep and download data from OSA
            [lam, opt_spec] = OSA_GetSpectrum(OSA_TCP_HANDLE, OSA_TRACE);
            
            % Define filename
            baseFileName = sprintf('Data_T%.1fC_I%.1fmA', current_temp, current_mA);
            
            % 1. Plot (Real-time feedback)
            figure(1); clf;
            plot(lam, opt_spec, '-b', 'LineWidth', 1.5);
            title(sprintf('Spectrum: %.2f mA | %.1f C', current_mA, current_temp));
            xlabel('Wavelength (nm)'); ylabel('Power (dBm)');
            grid on; drawnow;
            
            % 2. Save Plot image
            print(fullfile(tempDirPath, [sprintf('Spectrum_T%.1fC_I%.1fmA', current_temp, current_mA), '.png']), '-dpng', '-r300');
            
            % 3. Save Raw Data (.mat) - Best for MATLAB analysis
            save(fullfile(tempDirPath, [baseFileName, '.mat']), ...
                'lam', 'opt_spec', 'current_temp', 'current_res', 'current_mA', 'OSA_params');
            
            % 4. Save Export Data (.txt) - Best for Origin/Excel
            txtFile = fullfile(tempDirPath, [baseFileName, '.txt']);
            fileID = fopen(txtFile, 'wt');
            fprintf(fileID, 'Wavelength (nm)\tPower (dBm)\n');
            fclose(fileID);
            % Append data matrix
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
fprintf('\nShutting down...\n');

if ~isempty(ld_driver) && isvalid(ld_driver)
    % Set a safe "Parking" temperature (25 C) before shutting down
    safe_res = tempToResistance(25.0);
    fprintf('Setting safe temp (25C)...\n');
    write(ld_driver, sprintf('rtset %.2f\r\n', safe_res), "char");
    
    % Turn Laser Emission OFF
    fprintf('Turning Laser OFF...\n');
    write(ld_driver, sprintf('lason 0\r\n'), "char");
end

if ~isempty(OSA_TCP_HANDLE)
    % Close TCP connection to OSA
    writeline(OSA_TCP_HANDLE, 'CLOSE');
    fprintf('OSA Disconnected.\n');
end

clear all;

fprintf('Script finished.\n');

% =========================================================================
% SCRIPT: LIV_Measurement_Koheron.m
% =========================================================================
% DESCRIPTION:
%   Performs fully automated L-I-V (Light-Current-Voltage) characterization 
%   of a laser diode.
%
% OPERATING PRINCIPLE:
%   1. Connects to the Laser Driver (Serial) and Power Meter (VISA).
%   2. Iterates through Temperature Setpoints (defined by Resistance).
%   3. Uses a "Smart Stabilization Loop" to ensure thermal equilibrium without
%      infinite waiting (detects if stabilization stalls).
%   4. Sweeps the Injection Current.
%   5. Measures Voltage (Driver) and Optical Power (Meter).
%      * CRITICAL: Uses 'flush' command to synchronize serial communication.
%   6. Plots and saves data in real-time.
%
% HARDWARE CONFIGURATION:
%   1. Laser Driver: Koheron CTL200 (Interface: Serial/COM).
%   2. Power Meter: Thorlabs PM400 (Interface: USB/VISA).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear all; close all; clc;

% Clean up previous connections
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: CONFIGURATION
% =========================================================================

% --- EXPERIMENT ID ---
dirName = 'Laser_FPL1009P';

% --- HARDWARE ADDRESSES ---
LD_PORT = 'COMx'; % Update Serial Port (Check Device Manager)
PM_VISA_ADDRESS = 'USB0::0x1313::0x8075::xxxxxxx::INSTR'; % Update with your PM400 VISA Address

% --- MEASUREMENT VECTORS ---
% Current Sweep [mA]
% 0-10 (fine), 12-30 (medium), 31-60 (fine), 65-150 (coarse), 160-250 (coarse)
injectionCurrents = [0:0.5:10, 12:2:30, 31:1:60, 65:5:150, 160:10:250];

% Temperature Setpoints [C]
temperatures = [22.5, 25, 27.5, 30];

% Target Resistances [Ohm]
% IMPORTANT: These must match the 'temperatures' vector index-by-index.
% Use 'Thermistor_Calibration.m' to find these values.
targetResistances = [10732, 9630, 8668, 7826];

% --- STABILIZATION SETTINGS ---
resistanceTolerance = 200; % Tolerance window [Ohm]
tempWaitTime = 5;          % Check interval [seconds]

% --- FOLDER MANAGEMENT ---
% Create a timestamped folder for this specific run
dirFullName = strcat(dirName, '_', datestr(now, 'yyyymmdd_HHMMSS'));
dataStorageDirectory = '.\Data_LIV';
mkdir(dataStorageDirectory, dirFullName);

% Create Info File
fileID = fopen(fullfile(dataStorageDirectory, dirFullName, 'info.txt'), 'wt');
fprintf(fileID, 'L-I-V Characterization Experiment\n');
fprintf(fileID, 'Device: %s\n', dirName);
fprintf(fileID, 'Driver: Koheron CTL200\n');
fprintf(fileID, 'Meter:  Thorlabs PM400\n');
fclose(fileID);

% Initialize handles
ld_driver = []; pm_session = [];

try
    % =====================================================================
    % % SECTION 2: CONNECTION AND INITIALIZATION
    % =====================================================================
    fprintf('Connecting to hardware...\n');
    
    % 1. Connect Power Meter (VISA)
    pm_session = visadev(PM_VISA_ADDRESS);
    configureTerminator(pm_session, "LF");
    
    % 2. Connect Laser Driver (Serial)
    ld_driver = serialport(LD_PORT, 115200);
    ld_driver.Timeout = 5;
    
    % Configure Power Meter Wavelength
    fprintf('Configuring Power Meter (1550 nm)...\n');
    writeline(pm_session, 'SENS:CORR:WAV 1550');
    pause(0.5);

    % Verify Connections
    write(ld_driver, sprintf('version\r\n'), "char");
    pause(0.1); readline(ld_driver); % Ignore echo
    fprintf('Laser Driver: %s\n', strtrim(readline(ld_driver)));
    
    writeline(pm_session, '*IDN?');
    fprintf('Power Meter:  %s\n', readline(pm_session));

    % =====================================================================
    % % SECTION 3: MAIN MEASUREMENT LOOP (TEMPERATURE)
    % =====================================================================
    for iTempPoint = 1:numel(temperatures)
        targetRes = targetResistances(iTempPoint);
        currentTemp = temperatures(iTempPoint);
        
        fprintf('\n=================================================\n');
        fprintf('STEP %d/%d: Setting Temperature to %.1f C (%.0f Ohm)\n', ...
            iTempPoint, numel(temperatures), currentTemp, targetRes);
        
        % Set Resistance and Enable TEC
        write(ld_driver, sprintf('rtset %.1f\r\n', targetRes), "char");
        write(ld_driver, sprintf('tecon 1\r\n'), "char");
        pause(2);
        
        % --- SMART STABILIZATION LOOP ---
        % Prevents getting stuck if temperature drifts slightly.
        previous_error = inf;
        stalled_counter = 0;
        max_attempts = 60; 
        
        for attempt = 1:max_attempts
            % Flush buffer before reading to get fresh data
            flush(ld_driver);
            write(ld_driver, sprintf('rtact\r\n'), "char");
            pause(0.1); readline(ld_driver); % Ignore echo
            actualRes = str2double(readline(ld_driver));
            
            current_error = abs(actualRes - targetRes);
            
            if current_error <= resistanceTolerance
                fprintf('  >> Temperature Stabilized. Actual R: %.1f Ohm\n', actualRes);
                break; 
            end
            
            fprintf('  Stabilizing (%d/%d)... Error: %.1f Ohm\n', attempt, max_attempts, current_error);
            
            % Check if progress has stalled (error not decreasing)
            if current_error >= previous_error * 0.99
                stalled_counter = stalled_counter + 1;
            else
                stalled_counter = 0; % Reset counter if progress is made
            end
            
            if stalled_counter >= 5
                warning('Stabilization stalled (no progress for 5 checks). Continuing measurement.');
                break;
            end
            
            previous_error = current_error;
            pause(tempWaitTime);
        end
        
        % =================================================================
        % % SECTION 4: INNER LOOP (CURRENT SWEEP)
        % =================================================================
        figure(1); clf;
        
        % Pre-allocate arrays for speed
        laser.temperature{iTempPoint}.voltage = zeros(size(injectionCurrents));
        laser.temperature{iTempPoint}.power = zeros(size(injectionCurrents));

        for iCurrent = 1:numel(injectionCurrents)
            I_set = injectionCurrents(iCurrent);
            
            % Set Laser Current
            write(ld_driver, sprintf('ilaser %.2f\r\n', I_set), "char");
            
            % Initial Setup (Zeroing + Laser ON) - Only for the first point
            if iCurrent == 1
                fprintf('  Zeroing Power Meter...\n');
                writeline(pm_session, 'SENS:CORR:COLL:ZERO:INIT');
                pause(2);
                fprintf('  Turning Laser Output ON...\n');
                write(ld_driver, sprintf('lason 1\r\n'), "char");
                pause(1);
            end
            
            % --- VOLTAGE READING (CRITICAL FIX) ---
            % We try up to 3 times. 'flush' ensures we don't read the echo 
            % of a previous command as the voltage value.
            success = false;
            for retry = 1:3
                try
                    flush(ld_driver); % CLEAN THE BUFFER
                    write(ld_driver, sprintf('vlaser\r\n'), "char");
                    pause(0.1);
                    readline(ld_driver); % Read Echo (e.g., ">>vlaser")
                    v_str = readline(ld_driver); % Read Value
                    laser.temperature{iTempPoint}.voltage(iCurrent) = str2double(v_str);
                    success = true;
                    break;
                catch
                    pause(0.5);
                end
            end
            if ~success; error('Failed to read voltage after 3 retries.'); end
            
            % --- POWER READING ---
            writeline(pm_session, 'MEAS:POW?');
            laser.temperature{iTempPoint}.power(iCurrent) = 1e3 * str2double(readline(pm_session)); % Convert to mW
            
            % --- PLOTTING ---
            yyaxis left; 
            plot(injectionCurrents(1:iCurrent), laser.temperature{iTempPoint}.power(1:iCurrent), '-ob');
            ylabel('Optical Power (mW)');
            ylim([-5 120]);
            
            yyaxis right; 
            plot(injectionCurrents(1:iCurrent), laser.temperature{iTempPoint}.voltage(1:iCurrent), '-or');
            ylabel('Voltage (V)');
            ylim([0 2.5]);
            
            xlabel('Current (mA)');
            title(sprintf('%s (T=%.1f C)', dirName, currentTemp), 'Interpreter', 'none');
            grid on; drawnow;
        end
        
        % Turn off laser after sweep
        write(ld_driver, sprintf('lason 0\r\n'), "char");
        
        % =================================================================
        % % SECTION 5: SAVING DATA (Per Temperature)
        % =================================================================
        baseName = sprintf('%.1fC_%s', currentTemp, dirName);
        
        % Save Plot
        print(fullfile(dataStorageDirectory, dirFullName, [baseName, '.png']), '-dpng');
        
        % Save TXT File (Universal format)
        txtFile = fullfile(dataStorageDirectory, dirFullName, ['Data_', baseName, '.txt']);
        fileID = fopen(txtFile, 'wt');
        fprintf(fileID, 'LIV Data | Temp: %.1f C | Target R: %.0f Ohm\n', currentTemp, targetRes);
        fprintf(fileID, 'Current(mA)\tVoltage(V)\tPower(mW)\n');
        
        dataMat = [injectionCurrents(:), laser.temperature{iTempPoint}.voltage(:), laser.temperature{iTempPoint}.power(:)];
        for row = 1:size(dataMat, 1)
            fprintf(fileID, '%.4f\t%.4f\t%.4f\n', dataMat(row, :));
        end
        fclose(fileID);
        
        fprintf('  Data saved for %.1f C.\n', currentTemp);
    end
    
    % Disable TEC after all measurements
    write(ld_driver, sprintf('tecon 0\r\n'), "char");

catch ex
    fprintf('\nCRITICAL RUNTIME ERROR: %s\n', getReport(ex));
end

% =========================================================================
% % SECTION 6: FINAL SAVE & CLEANUP
% =========================================================================
fprintf('Saving raw MATLAB workspace...\n');
save(fullfile(dataStorageDirectory, dirFullName, 'RawData_FullSession.mat'), 'laser', 'injectionCurrents', 'temperatures');

fprintf('Closing connections...\n');
if exist('ld_driver', 'var'); clear ld_driver; end
if exist('pm_session', 'var'); clear pm_session; end


fprintf('Script finished successfully.\n');

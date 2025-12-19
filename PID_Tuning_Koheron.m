% =========================================================================
% SCRIPT: PID_Tuning_Koheron.m
% =========================================================================
% DESCRIPTION:
%   Interactive tool for tuning the PID controller of the Koheron CTL200
%   Laser Driver. It performs a "Step Response Test" to analyze system stability.
%
% OPERATING PRINCIPLE:
%   1. Connects to the laser driver via Serial Port.
%   2. Stabilizes the temperature at a Start Point using "Safe" (known) PID values.
%   3. Applies NEW (Experimental) PID values.
%   4. Triggers a sudden setpoint change (Step) to the Target Resistance.
%   5. Records and plots the temperature response over time.
%   6. Saves the results (Plot + Log) to a dedicated folder.
%
% HARDWARE CONFIGURATION:
%   1. Laser Driver: Koheron CTL200 (Interface: Serial/COM).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear all; close all; clc;

% Clean up previous connections to avoid conflicts
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: CONFIGURATION
% =========================================================================

% --- LASER IDENTIFICATION ---
% Define a unique ID. Results will be saved in a folder with this name.
laserID = 'Laser_Device_Generic'; % Generic name to avoid exposing specific lab inventory

% --- HARDWARE ADDRESS ---
LD_PORT = 'COMx'; % Update Serial Port (Check Device Manager)

% --- PID VALUES TO TEST (EXPERIMENTAL) ---
% Adjust these values to tune the controller response.
% P (Proportional): Speed of reaction.
% I (Integral):     Eliminates steady-state error (overshoot risk).
% D (Derivative):   Dampens oscillations (braking effect).
P_TUNE = 0.0020;  
I_TUNE = 0.0002; 
D_TUNE = 0.0010; 

% --- STEP RESPONSE TEST PARAMETERS ---
startResistance = 9630;    % Ohm (Starting Point, e.g., ~25.0 C)
targetResistance = 8668;   % Ohm (Step Target, e.g., ~27.5 C)
resistanceTolerance = 10;  % Tolerance for initial stabilization [Ohm]
testDuration = 60;         % Duration of the recording [seconds]
sampleInterval = 0.5;      % Data polling interval [seconds]

% --- FOLDER MANAGEMENT ---
% Create a directory structure: ./[LaserID]/PID_Tests/
resultsFolder = fullfile(pwd, laserID, 'PID_Tests');
if ~exist(resultsFolder, 'dir')
   mkdir(resultsFolder);
   fprintf('Created results directory: %s\n', resultsFolder);
end

% Initialize variables
ld_driver = [];
time_data = [];
resistance_data = [];

try
    % =====================================================================
    % % SECTION 2: CONNECTION AND INITIALIZATION
    % =====================================================================
    fprintf('Connecting to Laser Driver on %s...\n', LD_PORT);
    ld_driver = serialport(LD_PORT, 115200, 'Timeout', 5);
    
    fprintf('Enabling Temperature Controller (TEC)...\n');
    write(ld_driver, sprintf('tecon 1\r\n'), "char");
    pause(1);

    % =====================================================================
    % % SECTION 3: PRE-STABILIZATION (SAFE MODE)
    % =====================================================================
    % We use known, conservative PID values to reach the starting point safely.
    % This ensures the test always starts from a stable equilibrium.
    fprintf('Applying SAFE PID values for pre-stabilization (P=0.002, I=0.0001)...\n');
    write(ld_driver, sprintf('pgain 0.002\r\n'), "char"); pause(0.1);
    write(ld_driver, sprintf('igain 0.0001\r\n'), "char"); pause(0.1);
    write(ld_driver, sprintf('dgain 0\r\n'), "char"); pause(0.1);

    fprintf('Stabilizing at Start Point (%.1f Ohm). Please wait...\n', startResistance);
    write(ld_driver, sprintf('rtset %.1f\r\n', startResistance), "char");
    pause(2);
    
    % Stabilization Loop
    isStable = false;
    timeoutStabilization = 120; % Timeout in seconds
    tic;
    
    while ~isStable
        if toc > timeoutStabilization
            error('Timeout: Could not stabilize temperature within %d seconds.', timeoutStabilization);
        end
        
        % Read current resistance
        flush(ld_driver);
        write(ld_driver, sprintf('rtact\r\n'), "char");
        pause(0.1);
        readline(ld_driver); % Ignore echo
        actualResistance = str2double(readline(ld_driver));
        
        fprintf('  Current R: %.1f Ohm (Target: %.1f, Diff: %.1f)\n', ...
            actualResistance, startResistance, abs(actualResistance - startResistance));
            
        if abs(actualResistance - startResistance) <= resistanceTolerance
            isStable = true;
            fprintf('>> System Stabilized. Preparing for Step Response Test.\n\n');
        else
            pause(3); % Wait before next check
        end
    end
    
    % =====================================================================
    % % SECTION 4: STEP RESPONSE TEST (TUNING)
    % =====================================================================
    
    % Apply the NEW Experimental PID values
    fprintf('Applying TEST PID values: P=%.6f, I=%.6f, D=%.6f\n', P_TUNE, I_TUNE, D_TUNE);
    write(ld_driver, sprintf('pgain %.6f\r\n', P_TUNE), "char"); pause(0.1);
    write(ld_driver, sprintf('igain %.6f\r\n', I_TUNE), "char"); pause(0.1);
    write(ld_driver, sprintf('dgain %.6f\r\n', D_TUNE), "char"); pause(0.1);
    
    % Trigger the Step Change
    fprintf('Starting Test: Changing Target to %.1f Ohm.\n', targetResistance);
    write(ld_driver, sprintf('rtset %.1f\r\n', targetResistance), "char");
    
    % Setup Live Plot
    main_figure = figure(1); clf;
    hold on; grid on;
    title(sprintf('PID Step Response (P=%.4f, I=%.4f, D=%.4f)', P_TUNE, I_TUNE, D_TUNE));
    xlabel('Time (s)');
    ylabel('Resistance (Ohm)');
    
    % Plot target line
    yline(targetResistance, '--r', 'Target Setpoint', 'LineWidth', 1.5);
    % Initialize data line
    h_actual = plot(NaN, NaN, '-b', 'LineWidth', 1.5, 'DisplayName', 'Measured Resistance');
    legend('show');

    % Recording Loop
    tic; % Start timer
    while toc < testDuration
        % Query actual resistance
        flush(ld_driver);
        write(ld_driver, sprintf('rtact\r\n'), "char");
        pause(0.1);
        readline(ld_driver); % Ignore echo
        currentResistance = str2double(readline(ld_driver));
        
        % Store data
        currentTime = toc;
        time_data(end+1) = currentTime;
        resistance_data(end+1) = currentResistance;
        
        % Update Plot
        set(h_actual, 'XData', time_data, 'YData', resistance_data);
        xlim([0, testDuration]);
        
        % Dynamic Y-Axis scaling
        min_val = min([resistance_data, startResistance, targetResistance]) - 50;
        max_val = max([resistance_data, startResistance, targetResistance]) + 50;
        ylim([min_val, max_val]);
        
        drawnow;
        fprintf('Time: %.1fs | R: %.1f Ohm\n', currentTime, currentResistance);
        pause(sampleInterval);
    end
    
    fprintf('\nTest Completed Successfully.\n');
    
    % =====================================================================
    % % SECTION 5: SAVING RESULTS
    % =====================================================================
    fprintf('Saving data to files...\n');
    
    timestamp = datestr(now, 'yyyy-mm-dd_HH-MM-SS');
    
    % Define filenames
    fileBase = sprintf('PID_Step_P%.4f_I%.4f_%s', P_TUNE, I_TUNE, timestamp);
    resultsFilename_txt = fullfile(resultsFolder, [fileBase, '.txt']);
    resultsFilename_png = fullfile(resultsFolder, [fileBase, '.png']);
    
    % Save Plot
    saveas(main_figure, resultsFilename_png);
    fprintf('  > Plot saved: %s\n', resultsFilename_png);
    
    % Save Log File
    fileID = fopen(resultsFilename_txt, 'w');
    fprintf(fileID, '==================================================\n');
    fprintf(fileID, '          PID TUNING TEST REPORT\n');
    fprintf(fileID, '==================================================\n\n');
    fprintf(fileID, 'Laser ID:          %s\n', laserID);
    fprintf(fileID, 'Timestamp:         %s\n\n', datestr(now));
    
    fprintf(fileID, '--- TEST PARAMETERS ---\n');
    fprintf(fileID, 'Start Resistance:  %.1f Ohm\n', startResistance);
    fprintf(fileID, 'Target Resistance: %.1f Ohm (Step Change)\n', targetResistance);
    fprintf(fileID, 'Duration:          %d s\n\n', testDuration);
    
    fprintf(fileID, '--- PID SETTINGS TESTED ---\n');
    fprintf(fileID, 'P (Proportional):  %.6f\n', P_TUNE);
    fprintf(fileID, 'I (Integral):      %.6f\n', I_TUNE);
    fprintf(fileID, 'D (Derivative):    %.6f\n\n', D_TUNE);
    
    fprintf(fileID, '--- RAW DATA ---\n');
    fprintf(fileID, 'Time (s)\tResistance (Ohm)\n');
    fprintf(fileID, '-----------------------------------\n');
    for i = 1:length(time_data)
        fprintf(fileID, '%.3f\t\t%.2f\n', time_data(i), resistance_data(i));
    end
    
    fclose(fileID);
    fprintf('  > Data log saved: %s\n', resultsFilename_txt);
    
catch ex
    fprintf('\nCRITICAL ERROR: %s\n', ex.message);
    fprintf('Trace: %s\n', getReport(ex));
end 

% =========================================================================
% % SECTION 6: CLEANUP
% =========================================================================
if exist('ld_driver', 'var') && ~isempty(ld_driver) && isvalid(ld_driver)
    fprintf('Turning off Temperature Controller and closing connection...\n');
    try
        write(ld_driver, sprintf('tecon 0\r\n'), "char");
    catch
        % Ignore write errors during shutdown
    end
    clear ld_driver;
    fprintf('Connection closed.\n');

end

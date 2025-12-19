% =========================================================================
% SCRIPT: Thermistor_Calibration.m
% =========================================================================
% DESCRIPTION:
%   Automated tool for calibrating the laser thermistor (R-T Curve).
%   It determines the linear relationship between the Thermistor Resistance
%   (Ohms) and the actual Temperature (Degrees Celsius).
%
% OPERATING PRINCIPLE:
%   1. Sets the TEC (Thermo-Electric Cooler) to specific Resistance points.
%   2. Waits for thermal stabilization.
%   3. Reads the measured Temperature from the internal sensor.
%   4. Calculates the linear regression coefficients (Slope 'a', Intercept 'b').
%   5. Generates a report so you can update the main measurement scripts.
%
% HARDWARE CONFIGURATION:
%   1. Laser Driver: Koheron CTL200 (Interface: Serial/COM).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-16
% =========================================================================

clear all; close all; clc;

% Clean up previous connections
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: CONFIGURATION
% =========================================================================

% --- LASER IDENTIFICATION ---
% Unique ID for the device being calibrated.
% A folder with this name will be created for the results.
LASER_ID = 'Laser_Device_Generic'; % Generic ID to avoid exposing specific lab inventory

% --- HARDWARE SETTINGS ---
LD_PORT = 'COMx'; % Update Serial Port (Check Device Manager)

% --- CALIBRATION RANGE ---
% Define the resistance range to scan. 
% We scan from high R (low T) to low R (high T) or vice versa.
% Range: 14 kOhm (~20C) to 8 kOhm (~30C) covers the typical operating window.
calibrationResistances = 14000:-500:8000; 

% --- PID SETTINGS ---
% Use proven PID values to ensure stable temperature during calibration.
P_TUNE = 0.0020;
I_TUNE = 0.0002;
D_TUNE = 0.0010;

% --- STABILIZATION PARAMETERS ---
resistanceTolerance = 50; % Accepted error margin [Ohm]
waitTime = 5;             % Pause between checks [seconds]

% --- FOLDER MANAGEMENT ---
% Create directory: ./[LASER_ID]/Calibration/
resultsFolder = fullfile(pwd, LASER_ID, 'Calibration');
if ~exist(resultsFolder, 'dir')
   mkdir(resultsFolder);
   fprintf('Created results directory: %s\n', resultsFolder);
end

% Initialize data vectors
ld_driver = [];
recordedTemperatures = [];
recordedResistances = [];

try
    % =====================================================================
    % % SECTION 2: CONNECTION AND INITIALIZATION
    % =====================================================================
    fprintf('Connecting to Laser Driver on %s...\n', LD_PORT);
    ld_driver = serialport(LD_PORT, 115200, 'Timeout', 10);
    
    % Apply PID settings to ensure smooth thermal control
    fprintf('Configuring PID Controller (P=%.4f, I=%.4f, D=%.4f)...\n', P_TUNE, I_TUNE, D_TUNE);
    write(ld_driver, sprintf('pgain %.4f\r\n', P_TUNE), "char"); pause(0.1);
    write(ld_driver, sprintf('igain %.4f\r\n', I_TUNE), "char"); pause(0.1);
    write(ld_driver, sprintf('dgain %.4f\r\n', D_TUNE), "char"); pause(0.1);
    
    % Enable Temperature Controller
    write(ld_driver, sprintf('tecon 1\r\n'), "char");
    fprintf('TEC Controller Enabled.\n');

    % =====================================================================
    % % SECTION 3: CALIBRATION LOOP
    % =====================================================================
    for i = 1:numel(calibrationResistances)
        targetRes = calibrationResistances(i);
        fprintf('\n--- Point %d/%d: Setting Target R = %.1f Ohm ---\n', ...
            i, numel(calibrationResistances), targetRes);
        
        % Send setpoint command
        write(ld_driver, sprintf('rtset %.1f\r\n', targetRes), "char");
        pause(2); % Allow initial reaction time
        
        % --- STABILIZATION LOOP ---
        while true
            flush(ld_driver); % Clear buffer to get fresh data
            write(ld_driver, sprintf('rtact\r\n'), "char");
            pause(0.1);
            readline(ld_driver); % Ignore echo
            actualRes = str2double(readline(ld_driver));
            
            % Check if we are within tolerance
            if abs(actualRes - targetRes) <= resistanceTolerance
                fprintf('  -> Stabilized at: %.1f Ohm\n', actualRes);
                break; % Exit loop
            else
                fprintf('     Stabilizing... Current R: %.1f Ohm\n', actualRes);
                pause(waitTime);
            end
        end
        
        % --- MEASURE TEMPERATURE ---
        % Now that R is stable, we ask the driver what Temperature it measures.
        flush(ld_driver);
        write(ld_driver, sprintf('tact\r\n'), "char"); 
        pause(0.1);
        readline(ld_driver); % Ignore echo
        actualTemp = str2double(readline(ld_driver));
        
        fprintf('  -> Measured Temperature: %.3f C\n', actualTemp);
        
        % Store data points
        recordedResistances(end+1) = actualRes;
        recordedTemperatures(end+1) = actualTemp;
    end
    
catch ex
    fprintf('\nCRITICAL ERROR DURING CALIBRATION: %s\n', getReport(ex));
end

% =========================================================================
% % SECTION 4: SHUTDOWN
% =========================================================================
if exist('ld_driver', 'var') && isvalid(ld_driver)
    fprintf('Turning off TEC and closing connection...\n');
    write(ld_driver, sprintf('tecon 0\r\n'), "char");
    clear ld_driver;
    fprintf('Connection closed.\n');
end

% Check if we have data
if isempty(recordedResistances) || isempty(recordedTemperatures)
    fprintf('No data collected. Exiting.\n');
    return;
end

% =========================================================================
% % SECTION 5: DATA ANALYSIS AND REPORTING
% =========================================================================
fprintf('\nProcessing results...\n');

% Linear Regression (Curve Fitting)
% We assume T = a * R + b
% p(1) is the slope (a), p(2) is the intercept (b)
p = polyfit(recordedResistances, recordedTemperatures, 1);
a = p(1); 
b = p(2);
fitTemperatures = polyval(p, recordedResistances);

% 1. Create Plot
main_figure = figure;
plot(recordedResistances, recordedTemperatures, 'o', 'MarkerSize', 8, 'LineWidth', 1.5);
hold on;
plot(recordedResistances, fitTemperatures, 'r--', 'LineWidth', 2);
grid on;
title({'Thermistor R-T Calibration Curve', sprintf('Laser ID: %s', LASER_ID)});
xlabel('Resistance (Ohm)');
ylabel('Temperature (C)');
legend('Measured Points', 'Linear Fit', 'Location', 'best');
set(gca, 'XDir','reverse'); % Low Resistance = High Temperature
formula_text = sprintf('T = (%.6f * R) + %.4f', a, b);
text(0.95, 0.95, formula_text, 'Units', 'normalized', 'HorizontalAlignment', 'right', 'VerticalAlignment', 'top', 'BackgroundColor', 'w');

% 2. Save Files
timestamp = datestr(now, 'yyyy-mm-dd_HH-MM-SS');
filename_base = sprintf('CALIBRATION_RT_%s', timestamp);

resultsFilename_txt = fullfile(resultsFolder, [filename_base, '.txt']);
resultsFilename_png = fullfile(resultsFolder, [filename_base, '.png']);
resultsFilename_mat = fullfile(resultsFolder, [filename_base, '.mat']);

% Save Raw Data (.mat)
save(resultsFilename_mat, 'recordedTemperatures', 'recordedResistances', 'a', 'b');

% Save Image (.png)
saveas(main_figure, resultsFilename_png);

% Save Text Report (.txt)
fileID = fopen(resultsFilename_txt, 'w');
fprintf(fileID, '==================================================\n');
fprintf(fileID, '      THERMISTOR CALIBRATION REPORT (T-R)\n');
fprintf(fileID, '==================================================\n\n');
fprintf(fileID, 'Laser ID:   %s\n', LASER_ID);
fprintf(fileID, 'Date:       %s\n\n', datestr(now, 'yyyy-mm-dd HH:MM:SS'));

fprintf(fileID, '--- LINEAR REGRESSION RESULTS ---\n');
fprintf(fileID, 'Model: Temperature = a * Resistance + b\n\n');
fprintf(fileID, 'Coefficient a (Slope):      %.8f C/Ohm\n', a);
fprintf(fileID, 'Coefficient b (Intercept):  %.4f C\n\n', b);

fprintf(fileID, '--- FORMULA FOR LIV SCRIPTS ---\n');
fprintf(fileID, 'CAL_A = %.8f;\n', a);
fprintf(fileID, 'CAL_B = %.4f;\n\n', b);

fprintf(fileID, '--- MEASURED POINTS ---\n');
fprintf(fileID, 'Resistance (Ohm)\tTemperature (C)\n');
fprintf(fileID, '------------------------------------------\n');
for k = 1:length(recordedResistances)
    fprintf(fileID, '%.2f\t\t\t\t%.4f\n', recordedResistances(k), recordedTemperatures(k));
end
fclose(fileID);

fprintf('Calibration Complete.\n');
fprintf('  > Coefficients: a = %.8f, b = %.4f\n', a, b);

fprintf('  > Report saved to: %s\n', resultsFilename_txt);

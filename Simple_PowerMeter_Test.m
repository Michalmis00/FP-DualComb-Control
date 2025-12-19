% =========================================================================
% SCRIPT: Simple_PowerMeter_Test.m
% =========================================================================
% DESCRIPTION:
%   Diagnostic script for the Thorlabs PM400 Power Meter.
%   Establishes a connection via USB (VISA), sets the wavelength,
%   zeroes the meter, and reads basic measurement values.
%
% OPERATING PRINCIPLE:
%   1. Connects to the device using the VISA address (USBTMC protocol).
%   2. Sets the wavelength correction (critical for accuracy).
%   3. Performs a zeroing operation (nulling the background noise).
%   4. Measures and displays Power (W), Current (A), and Voltage (V).
%
% HARDWARE CONFIGURATION:
%   1. Power Meter: Thorlabs PM400 (Interface: USB/VISA).
%
% AUTHOR: Michał Biel
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear all; close all; clc;

% Clean up previous connections to avoid "Resource Busy" errors
if ~isempty(instrfindall); delete(instrfindall); end

% =========================================================================
% % SECTION 1: CONFIGURATION
% =========================================================================

% VISA Address for Thorlabs PM400
% You can find this address in NI-MAX or Windows Device Manager.
PM_VISA_ADDRESS = 'USB0::0x1313::0x8075::xxxxxxx::INSTR'; % Update with your device Serial Number

% Wavelength for calibration correction [nm]
% The sensor sensitivity depends on the wavelength. Setting this ensures
% the power reading is accurate for your specific laser.
TEST_WAVELENGTH = 1550; 

% =========================================================================
% % SECTION 2: CONNECTION AND INITIALIZATION
% =========================================================================

fprintf('Connecting to Power Meter (%s)...\n', PM_VISA_ADDRESS);

try
    % Create a connection to the VISA object
    % We use 'visadev' because the device is connected via USBTMC, not a simple COM port.
    pm = visadev(PM_VISA_ADDRESS);
    
    % Set the Terminator to "Line Feed" (LF)
    % SCPI commands must end with this character for the device to process them.
    configureTerminator(pm, "LF");
    
    % Verify connection by asking "Who are you?" (*IDN? query)
    writeline(pm, '*IDN?');
    devID = readline(pm);
    fprintf('Connected to: %s\n', strtrim(devID));
    
catch ex
    fprintf('CONNECTION ERROR: %s\n', ex.message);
    fprintf('Tip: Check if the USB cable is connected and the address is correct.\n');
    return;
end

try
    % --- WAVELENGTH CONFIGURATION ---
    fprintf('Setting correction wavelength to %d nm...\n', TEST_WAVELENGTH);
    % Command: SENS:CORR:WAV sets the wavelength for the correction table
    writeline(pm, sprintf('SENS:CORR:WAV %d', TEST_WAVELENGTH));
    
    % --- ZEROING PROCESS ---
    fprintf('Zeroing the meter (Please cover the sensor if required)...\n');
    % Command: SENS:CORR:COLL:ZERO:INIT starts the zeroing procedure
    writeline(pm, 'SENS:CORR:COLL:ZERO:INIT');
    
    % Pause for 2 seconds to allow the hardware to complete the zeroing
    pause(2); 
    fprintf('Zeroing completed.\n');

    % =====================================================================
    % % SECTION 3: MEASUREMENTS
    % =====================================================================
    fprintf('\n--- Taking Measurements ---\n');

    % 1. Measure Power [Watts]
    % 'MEAS:POW?' does three things: Configures for power, initiates measurement, and returns result.
    writeline(pm, 'MEAS:POW?');
    power_W = str2double(readline(pm)); % Convert string response to number
    
    % 2. Measure Photodiode Current [Amperes]
    % Useful for debugging the raw sensor response.
    writeline(pm, 'MEAS:CURR?');
    current_A = str2double(readline(pm));
    
    % 3. Measure Analog Output Voltage [Volts]
    writeline(pm, 'MEAS:VOLT?');
    voltage_V = str2double(readline(pm));

    % --- DISPLAY RESULTS ---
    fprintf('Optical Power:   %.9f W (%.3f mW)\n', power_W, power_W*1000);
    fprintf('Sensor Current:  %.9f A\n', current_A);
    fprintf('Analog Voltage:  %.4f V\n', voltage_V);
    
catch ex
    fprintf('MEASUREMENT ERROR: %s\n', ex.message);
end

% =========================================================================
% % SECTION 4: CLEANUP
% =========================================================================
% Clear the object to free the USB resource for other programs
clear pm;

fprintf('\nConnection closed. Script finished.\n');

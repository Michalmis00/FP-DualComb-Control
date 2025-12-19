% =========================================================================
% SCRIPT: Data_Analysis_Beat_Finder.m
% =========================================================================
% DESCRIPTION:
%   Automated post-processing tool for batch analysis of RF spectrum data.
%   It scans a directory of .mat files to identify, score, and rank signal 
%   regions containing significant "beating" (rapid oscillations).
%
% OPERATING PRINCIPLE:
%   1.  "Focus on the Top" Strategy: Locates the absolute signal maximum 
%       (carrier) and narrows analysis to a zone around it.
%   2.  Multi-Stage Filtering: Uses a sliding window to discard noise, 
%       glitches, and steep slopes.
%   3.  Scoring Algorithm: Evaluates valid windows based on:
%       - Peak Density (How many beat notes?)
%       - Average Amplitude (How deep/clear are the beats?)
%       - Overall Score (Density * Amplitude^2).
%
% OUTPUT:
%   Generates 3 summary plots showing the "Best" signals found in the dataset.
%
% AUTHOR: Michał Biel 
% LAST MODIFIED: 2025-12-19
% =========================================================================

clear; clc; close all;

% =========================================================================
% % SECTION 1: CONFIGURATION
% =========================================================================

% --- INPUT DATA DIRECTORY ---
% IMPORTANT: Change this path to the folder containing your .mat measurement files.
folder_path = '.\Data\'; % Placeholder: Place your .mat files in a 'Data' subfolder

% --- SLIDING WINDOW PARAMETERS ---
window_width_ghz = 2.0; % [GHz] Width of the analysis window.
window_step_ghz = 0.1;  % [GHz] Step size for the sliding window (lower = more precise).

% --- PEAK DETECTION SETTINGS ---
% These parameters define what counts as a valid "beat note".
absolute_min_power_dbm = -95.0; % [dBm] Hard noise floor threshold.
peak_finding_params = {
    'MinPeakProminence', 1.5, ...   % [dB] Minimum vertical rise (contrast) of a peak.
    'MinPeakDistance', 0.005, ...   % [GHz] Minimum spacing between peaks.
    'MinPeakHeight', absolute_min_power_dbm 
};

% --- INTELLIGENT FILTERING ---
zone_width_around_max_ghz = 4.0;   % [GHz] Analyze only this range around the main carrier.
power_threshold_below_max_db = 15; % [dB] Ignore windows much weaker than the max peak.
max_trend_slope = 3.5;             % [dB/GHz] Ignore regions with steep slopes (artifacts).
max_allowed_jump_db = 5.0;         % [dB] Ignore sudden glitches/discontinuities.

% --- SCORING METHOD ---
% Choose how to rank the "Best" result (1, 2, or 3).
% 1 = Balanced (Quantity * Quality^2) -> RECOMMENDED
% 2 = Density Focus (Rewards tightly packed peaks)
% 3 = Quality Focus (Rewards deep modulation depth)
overall_score_method = 1; 

% =========================================================================
% % SECTION 2: FILE SCANNING AND ANALYSIS
% =========================================================================

% Determine Score Title based on method
switch overall_score_method
    case 1, overall_score_title = ' 3. FINAL RESULT (Quantity * Quality^2)';
    case 2, overall_score_title = ' 3. FINAL RESULT ((Qty * Quality^2) / Distance)';
    case 3, overall_score_title = ' 3. FINAL RESULT (Qty * Quality^3)';
    otherwise, error('Invalid score method selected.');
end

% Initialize "Best Found" structures
bestDensity = struct('value', 0, 'file', '', 'window', [], 'data', [], 'pks', [], 'locs', []);
bestAmplitude = struct('value', -inf, 'file', '', 'window', [], 'data', []);
bestOverall = struct('score', -inf, 'file', '', 'window', [], 'data', [], 'details', []);

% Find all .mat files recursively
mat_files = dir(fullfile(folder_path, '**','*.mat'));
if isempty(mat_files)
    error('No .mat files found in: %s', folder_path); 
end

fprintf('Found %d files. Starting analysis...\n', length(mat_files));
h_waitbar = waitbar(0, 'Starting analysis...', 'Name', 'Processing Files');

% --- MAIN LOOP ---
for i = 1:length(mat_files)
    if ~ishandle(h_waitbar), disp('Stopped by user.'); break; end
    waitbar(i/length(mat_files), h_waitbar, sprintf('Analyzing file %d/%d', i, length(mat_files)));
    
    % Load Data
    full_file_path = fullfile(mat_files(i).folder, mat_files(i).name);
    load(full_file_path, 'rf_freq', 'rf_spec');
    
    % Validate Data
    if ~exist('rf_freq', 'var') || ~exist('rf_spec', 'var'), continue; end
    rf_freq = rf_freq / 1e9; % Convert Hz to GHz

    % 1. Strategy: Focus on the Top (Find Carrier)
    [max_power, idx_max] = max(rf_spec);
    freq_at_max = rf_freq(idx_max);
    
    analysis_range_ghz = [freq_at_max - zone_width_around_max_ghz/2, freq_at_max + zone_width_around_max_ghz/2];
    dynamic_threshold = max_power - power_threshold_below_max_db;

    % 2. Sliding Window Analysis
    for window_start = analysis_range_ghz(1) : window_step_ghz : (analysis_range_ghz(2) - window_width_ghz)
        window_end = window_start + window_width_ghz;
        idx_window = rf_freq >= window_start & rf_freq < window_end;
        
        % Skip if window is empty or too small
        if sum(idx_window) < 50, continue; end 
        
        freq_win = rf_freq(idx_window);
        spec_win = rf_spec(idx_window);
        
        % --- VALIDATION FILTERS ---
        if mean(spec_win) < absolute_min_power_dbm, continue; end % Too quiet
        if mean(spec_win) < dynamic_threshold, continue; end      % Too weak vs carrier
        if any(abs(diff(spec_win)) > max_allowed_jump_db), continue; end % Glitch detected
        
        % Check Trend Slope (Polyfit)
        p = polyfit(freq_win, movmedian(spec_win, 50), 1);
        if abs(p(1)) > max_trend_slope, continue; end % Slope too steep
        
        % --- PEAK DETECTION ---
        [pks, locs, ~, proms] = findpeaks(spec_win, freq_win, peak_finding_params{:});
        peak_density = length(pks);
        
        % Check "Best Density"
        if peak_density > bestDensity.value
            bestDensity.value = peak_density;
            bestDensity.file = full_file_path;
            bestDensity.window = [window_start, window_end];
            bestDensity.data.freq = rf_freq; bestDensity.data.spec = rf_spec;
            bestDensity.pks = pks; bestDensity.locs = locs;
        end
        
        % Check "Best Overall" and "Best Amplitude" (Only if enough peaks exist)
        if peak_density >= 15
            average_amplitude = mean(proms);
            
            % Calculate Score based on selected method
            if overall_score_method == 1
                score = peak_density * (average_amplitude^2);
            elseif overall_score_method == 2
                avg_dist = mean(diff(locs));
                score = (peak_density * (average_amplitude^2)) / (1 + avg_dist);
            else
                score = peak_density * (average_amplitude^3);
            end

            % Update Best Amplitude
            if average_amplitude > bestAmplitude.value
                bestAmplitude.value = average_amplitude;
                bestAmplitude.file = full_file_path;
                bestAmplitude.window = [window_start, window_end];
                bestAmplitude.data.freq = rf_freq; bestAmplitude.data.spec = rf_spec;
            end
            
            % Update Best Overall Score
            if score > bestOverall.score
                bestOverall.score = score;
                bestOverall.file = full_file_path;
                bestOverall.window = [window_start, window_end];
                bestOverall.data.freq = rf_freq; bestOverall.data.spec = rf_spec;
                bestOverall.details.amplitude = average_amplitude;
                bestOverall.details.peaks = peak_density;
            end
        end
    end
end

if ishandle(h_waitbar), close(h_waitbar); end
fprintf('Analysis complete.\n');

% =========================================================================
% % SECTION 3: VISUALIZATION
% =========================================================================

if isempty(bestDensity.file)
    disp('No regions meeting the criteria were found.'); 
    return; 
end

% Plot 1: Highest Peak Density
figure('Name', '1. Highest Peak Density', 'NumberTitle', 'off');
plot(bestDensity.data.freq, bestDensity.data.spec, 'g-', 'LineWidth', 1.5); hold on;
win = bestDensity.window; yl = [-105, -60];
% Highlight Region of Interest
patch([win(1) win(2) win(2) win(1)], [yl(1) yl(1) yl(2) yl(2)], 'r', 'FaceAlpha', 0.2, 'EdgeColor', 'none');
plot(bestDensity.locs, bestDensity.pks, 'ro', 'MarkerSize', 5, 'MarkerFaceColor', 'r');
title({'1. HIGHEST PEAK DENSITY', ...
       sprintf('Peaks: %d | File: %s', length(bestDensity.pks), bestDensity.file)}, 'Interpreter', 'none');
xlabel('Frequency (GHz)'); ylabel('Power (dBm)'); grid on; xlim([1, 20]); ylim(yl);

% Plot 2: Highest Average Amplitude
if ~isempty(bestAmplitude.file)
    figure('Name', '2. Highest Beat Amplitude', 'NumberTitle', 'off');
    plot(bestAmplitude.data.freq, bestAmplitude.data.spec, 'm-', 'LineWidth', 1.5); hold on;
    win = bestAmplitude.window;
    patch([win(1) win(2) win(2) win(1)], [yl(1) yl(1) yl(2) yl(2)], 'r', 'FaceAlpha', 0.2, 'EdgeColor', 'none');
    title({'2. HIGHEST BEAT PROMINENCE', ...
           sprintf('Avg Prominence: %.2f dB | File: %s', bestAmplitude.value, bestAmplitude.file)}, 'Interpreter', 'none');
    xlabel('Frequency (GHz)'); ylabel('Power (dBm)'); grid on; xlim([1, 20]); ylim(yl);
end

% Plot 3: Best Overall (Winner)
if ~isempty(bestOverall.file)
    figure('Name', '3. Best Overall Score', 'NumberTitle', 'off');
    plot(bestOverall.data.freq, bestOverall.data.spec, 'c-', 'LineWidth', 1.5); hold on;
    win = bestOverall.window;
    patch([win(1) win(2) win(2) win(1)], [yl(1) yl(1) yl(2) yl(2)], 'r', 'FaceAlpha', 0.3, 'EdgeColor', 'r');
    title({overall_score_title, ...
       sprintf('Score: %.2f | Peaks: %d | Avg Amp: %.1f dB', bestOverall.score, bestOverall.details.peaks, bestOverall.details.amplitude), ...
       sprintf('File: %s', bestOverall.file)}, 'Interpreter', 'none');
    xlabel('Frequency (GHz)'); ylabel('Power (dBm)'); grid on; xlim([1, 20]); ylim(yl);
end


fprintf('Plots generated successfully.\n');

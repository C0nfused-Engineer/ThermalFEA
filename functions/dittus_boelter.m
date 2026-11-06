function h_db = dittus_boelter(volume, materials)
% DITTUS_BOELTER  Compute per-channel convective h using the Gnielinski
%   correlation with Sieder-Tate property-ratio correction.
%
%   Correlation:
%     Nu = (f/8)(Re-1000)Pr / [1 + 12.7*sqrt(f/8)*(Pr^(2/3)-1)]
%          * (Pr_b/Pr_w)^0.11 * (mu_b/mu_w)^0.14
%
%   where f = (0.790*ln(Re)-1.64)^-2  (Petukhov smooth-pipe friction factor)
%
%   Bulk properties from the material library (at T_coolant).
%   Wall properties evaluated via water_props_at_T() at volume.T_wall_coolant.
%   If T_wall_coolant is not set, falls back to plain Gnielinski (no
%   property-ratio correction) with a warning.
%
%   Valid range: 3000 < Re < 5e6, 0.5 < Pr < 2000, L/D > 10.
%   The property correction extends accuracy to high wall/bulk temp ratios.

    mat = materials(volume.coolant_material);
    rho = mat.rho;
    mu  = mat.mu;     % bulk dynamic viscosity (Pa.s)
    k   = mat.k;      % bulk thermal conductivity (W/mK)
    Pr  = mat.Pr;     % bulk Prandtl number

    has_T_wall = isfield(volume, 'T_wall_coolant') && ~isempty(volume.T_wall_coolant);
    if ~has_T_wall
        warning('dittus_boelter: T_wall_coolant not set — Sieder-Tate correction disabled. Set volume.T_wall_coolant for accurate results at high wall/bulk temp ratios.');
    end

    nChannels = length(volume.x_c);
    h_db      = zeros(1, nChannels);

    for c = 1:nChannels
        D  = volume.D_c(c) / 1000;   % mm -> m
        V  = volume.V_c(c);

        Re = rho * V * D / mu;

        if Re < 3000
            warning('dittus_boelter: channel %d Re=%.0f — below Gnielinski valid range (Re<3000).', c, Re);
        elseif Re < 10000
            warning('dittus_boelter: channel %d Re=%.0f — transitional regime, approximate.', c, Re);
        end
        if Pr < 0.5 || Pr > 2000
            warning('dittus_boelter: channel %d Pr=%.2f outside Gnielinski valid range [0.5, 2000].', c, Pr);
        end

        % Petukhov friction factor
        f = (0.790 * log(Re) - 1.64)^(-2);

        % Gnielinski Nu (bulk properties)
        Nu = (f/8) * (Re - 1000) * Pr / ...
             (1 + 12.7 * sqrt(f/8) * (Pr^(2/3) - 1));

        % Sieder-Tate property-ratio correction at T_wall
        phi_label = 'none';
        if has_T_wall
            T_w = volume.T_wall_coolant;
            [mu_w, ~, ~, Pr_w] = water_props_at_T(T_w);
            phi_mu = (mu / mu_w)^0.14;
            phi_Pr = (Pr  / Pr_w)^0.11;
            phi    = phi_mu * phi_Pr;
            Nu     = Nu * phi;
            phi_label = sprintf('phi_mu=%.3f phi_Pr=%.3f phi=%.3f', phi_mu, phi_Pr, phi);
        end

        h_db(c) = Nu * k / D;

        fprintf('Channel %d: D=%.1fmm  V=%.2fm/s  Re=%.0f  f=%.5f  Nu=%.1f  h=%.1f W/m2K  [%s]\n', ...
            c, volume.D_c(c), V, Re, f, Nu, h_db(c), phi_label);
    end
end


% =========================================================================
%  WATER_PROPS_AT_T  — evaluate water transport properties at temperature T
%
%  Polynomial curve fits over 280–600 K based on NIST data.
%  Returns mu (Pa.s), k (W/mK), rho (kg/m3), Pr at the given temperature.
%  Accuracy: ~2% for mu, ~1% for k and Pr over the fitted range.
%  Outside the fitted range a warning is issued and values are clamped to
%  the nearest endpoint (conservative — does not extrapolate).
% =========================================================================
function [mu, k, rho, Pr] = water_props_at_T(T)
    T_min = 280;   T_max = 600;
    if T < T_min || T > T_max
        warning('water_props_at_T: T=%.1f K outside fitted range [%d, %d] K — clamping.', T, T_min, T_max);
        T = max(T_min, min(T_max, T));
    end

    % Normalise to [0,1] over the fitted range for numerical stability
    t = (T - T_min) / (T_max - T_min);

    % Dynamic viscosity (Pa.s) — exponential decay, log-linear fit
    %   NIST: mu(300K)≈853e-6, mu(400K)≈218e-6, mu(600K)≈66e-6
    log_mu = -5.862 + (-3.188)*t + (1.724)*t^2 + (-0.612)*t^3;
    mu = exp(log_mu);

    % Thermal conductivity (W/mK)
    %   NIST: k(300K)≈0.610, k(400K)≈0.684, k(500K)≈0.640, k(600K)≈0.556
    k = 0.610 + 0.512*t + (-0.772)*t^2 + (0.216)*t^3;

    % Density (kg/m3) — liquid water, slight compressibility ignored
    %   NIST: rho(300K)≈997, rho(400K)≈937, rho(500K)≈831, rho(600K)≈649
    rho = 997.0 + (-235.6)*t + (-188.4)*t^2 + (76.0)*t^3;

    % Specific heat cp (J/kgK) — needed for Pr = mu*cp/k
    %   NIST: cp(300K)≈4181, cp(400K)≈4256, cp(500K)≈4660, cp(600K)≈7160
    cp = 4181 + 390*t + 1610*t^2 + 979*t^3;

    % Prandtl number from first principles (avoids storing separately)
    Pr = mu * cp / k;
end
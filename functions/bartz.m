function h_g = bartz(centroids, simparams)
% BARTZ  Compute local convective heat transfer coefficient using the Bartz
%        equation with area-ratio correction derived from mesh geometry.
%
%   centroids  - Nx3 matrix of inner face centroid coordinates (m)
%                X is axial, Y and Z are radial
%   simparams  - Struct with fields:
%     .D_t       - Throat diameter (m)
%     .r_t       - Throat radius of curvature (m)
%     .p_c       - Chamber pressure (Pa)
%     .T_c       - Chamber temperature (K)
%     .T_wall_ref- Wall temperature for sigma correction (K). Fixed value
%                  set once in ThermalFEA.m. Use your best estimate of the
%                  mean steady-state inner wall temperature. A lower value
%                  gives higher h_g (conservative). Requires clearing the
%                  assembly cache if changed between runs.
%     .M_mol     - Molar mass of combustion gas (kg/mol)
%     .gamma     - Specific heat ratio
%     .mu        - Dynamic viscosity (Pa.s)
%     .Pr        - Prandtl number
%     .cp_g      - Gas specific heat (J/kgK)
%
%   Returns:
%     h_g - Nx1 vector of local heat transfer coefficients (W/m2K)

    R_u   = 8.314;
    R_gas = R_u / simparams.M_mol;
    g     = simparams.gamma;

    %% --- Throat reference quantities ---
    c_star = sqrt(R_gas * simparams.T_c / g) * ...
             (2/(g+1))^(-(g+1)/(2*(g-1))) * sqrt((g+1)/2);

    G_t = simparams.p_c / c_star;

    h_0 = (0.026 / simparams.D_t^0.2) ...
        * (simparams.mu^0.2 * simparams.cp_g / simparams.Pr^0.6) ...
        * G_t^0.8 ...
        * (simparams.D_t / simparams.r_t)^0.1;

    fprintf('Bartz: c*=%.1f m/s, G_t=%.2f kg/m2s, h_0=%.2f W/m2K\n', c_star, G_t, h_0);

    %% --- Local radius and area ratio from mesh centroids ---
    % Work entirely in centroid index space — never sort, to keep 1:1
    % correspondence between R_face(i), AR(i), and centroids(i,:).
    x_max    = max(centroids(:,1));
    X_thresh = 0.40 * x_max;

    R_face = sqrt(centroids(:,2).^2 + centroids(:,3).^2);  % Nx1, unsorted

    % Outlier-reject on a temporary sorted copy only to find R_chamber
    R_sorted = sort(R_face);
    rm        = isoutlier(R_sorted);
    R_chamber = max(R_sorted(~rm));

    % Clamp chamber section to R_chamber so AR stays >= 1 there
    R_eff = R_face;
    R_eff(centroids(:,1) <= X_thresh) = R_chamber;

    % Throat: minimum radius across all (clamped) faces
    R_t = min(R_eff);

    % X location of throat: centroid(s) whose clamped radius == R_t
    throat_candidates = find(R_eff == R_t);
    x_throat          = mean(centroids(throat_candidates, 1));

    AR = (R_eff / R_t).^2;

    fprintf('Chamber section (X < %.4f m): R=%.4f m, AR=%.2f\n', ...
        X_thresh, R_chamber, R_chamber^2/R_t^2);
    fprintf('Throat: R_t=%.4f m, x_throat=%.4f m\n', R_t, x_throat);

    %% --- Local Mach number via Newton iteration ---
    M_local = zeros(size(AR));
    for i = 1:length(AR)
        if centroids(i,1) <= x_throat
            M_local(i) = mach_from_AR(AR(i), g, 'sub');
        else
            M_local(i) = mach_from_AR(AR(i), g, 'sup');
        end
    end

    %% --- Adiabatic wall temperature ---
    T_aw = simparams.T_c ./ (1 + (g-1)/2 * M_local.^2) ...
           .* (1 + simparams.Pr^0.33 * (g-1)/2 .* M_local.^2);

    %% --- Bartz correction factor sigma ---
    T_w   = simparams.T_wall_ref;
    sigma = (0.5 * (T_w ./ T_aw) .* (1 + (g-1)/2 .* M_local.^2) + 0.5).^(-0.68) ...
          .* (1 + (g-1)/2 .* M_local.^2).^(-0.12);

    fprintf('Bartz sigma: T_wall_ref=%.1f K, T_aw range=[%.1f, %.1f] K\n', ...
        T_w, min(T_aw), max(T_aw));

    %% --- Local h_g ---
    h_g = h_0 .* (1./AR).^0.9 .* sigma;

    fprintf('Bartz h_g range: %.2f - %.2f W/m2K\n', min(h_g), max(h_g));
end


function M = mach_from_AR(AR, g, regime)
    AR_func = @(M) (1./M) .* ((2/(g+1)) .* (1 + (g-1)/2 .* M.^2)).^((g+1)/(2*(g-1)));

    if AR <= 1.0; M = 1.0; return; end
    M = 0.5 * strcmp(regime,'sub') + 2.0 * strcmp(regime,'sup');

    for iter = 1:50
        f  = AR_func(M) - AR;
        dM = 1e-6 * M;
        df = (AR_func(M+dM) - AR_func(M-dM)) / (2*dM);
        M  = M - f/df;
        M  = max(M, 1e-6);
        if abs(f) < 1e-8; break; end
    end
end
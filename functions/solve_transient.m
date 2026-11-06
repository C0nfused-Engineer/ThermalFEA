function [T_hist, q_hist, t_hist, T_final] = solve_transient(mesh, M_mass, K_conv, f_conv, LD, A_sys, q_perm, scale, nNodes, meshparams, simparams)
% SOLVE_TRANSIENT  Implicit backwards-Euler transient thermal solve.
%   Uses PCG with diagonal-scaled incomplete Cholesky preconditioner.
%
%   Scaling convention (S = diag(scale), scale = 1/sqrt(diag(A_sys))):
%     Scaled system:   A_sc * u = rhs_sc
%     where  A_sc  = S * A_sys * S       (unit diagonal)
%            u     = S^{-1} * T          (scaled temperature, u = T ./ scale)
%            rhs_sc= S * (M*T_old + dt*f) = S*M*S*u_old + dt*S*f
%     Recover: T = S * u = u .* scale
%
%   Tuning knobs in simparams:
%     .pcg_tol      - relative residual tolerance      (default 1e-4)
%     .pcg_maxit    - max PCG iterations per step      (default 50)
%     .save_every_s - snapshot interval in sim-seconds (default 1.0)

    %% --- Parameters with defaults ---
    if ~isfield(simparams, 'pcg_tol');      simparams.pcg_tol      = 1e-4; end
    if ~isfield(simparams, 'pcg_maxit');    simparams.pcg_maxit    = 50;   end
    if ~isfield(simparams, 'save_every_s'); simparams.save_every_s = 1.0;  end

    timeSteps = round(simparams.t_end / simparams.dt);
    saveEvery = max(1, round(simparams.save_every_s / simparams.dt));
    nSaved    = ceil(timeSteps / saveEvery) + 1;

    fprintf('Allocating history: %d nodes x %d snapshots (%.1f MB)...\n', ...
        nNodes, nSaved, nNodes * nSaved * 4 / 1e6);

    T_hist = zeros(nNodes, nSaved, 'single');
    q_hist = zeros(nNodes, nSaved, 'single');
    t_hist = zeros(1, nSaved);

    %% --- Inverse permutation ---
    inv_perm         = zeros(nNodes, 1);
    inv_perm(q_perm) = 1:nNodes;

    %% --- Scaled, reordered system ---
    % S = diag(scale), scale = 1/sqrt(diag(A_sys)) from factorize
    % A_sc = S*A*S has unit diagonal — well conditioned for ichol/PCG
    % u = T ./ scale  (scaled temperature variable)
    % T = u .* scale  (recover physical temperature)

    % Build A_sc and reorder
    A_sc = spdiags(scale, 0, nNodes, nNodes) * A_sys * spdiags(scale, 0, nNodes, nNodes);
    A_sc = (A_sc + A_sc') / 2;          % symmetrize
    A_r  = A_sc(q_perm, q_perm);        % reorder for PCG (matches LD ordering)

    % M_mass is diagonal. In scaled space: S*M*S has diagonal scale.^2 .* M_diag
    M_diag   = full(diag(M_mass));
    M_sc_r   = (scale.^2 .* M_diag);    % diag of S*M*S, then reorder:
    M_sc_r   = M_sc_r(q_perm);

    % Constant RHS contribution: dt * S * f_conv, reordered
    f_sc     = scale .* f_conv;          % S * f_conv
    f_sc_r   = f_sc(q_perm);            % reorder
    f_rhs    = simparams.dt * f_sc_r;   % fixed each step

    % Pre-transpose LD once
    LDt = LD';

    reportStep = max(1, floor(timeSteps / 10));

    %% --- Initial temperature ---
    T = zeros(nNodes, 1);
    nVol = length(mesh.volumes);
    for v = 1:nVol
        v_id          = mesh.volumes(v).id;
        vol_elem_mask = (mesh.elem_vol == v_id);
        vol_nodes     = unique(mesh.elem(vol_elem_mask, :));
        T(vol_nodes)  = mesh.volumes(v).T_init;
    end

    % Convert to scaled variable u = T ./ scale, then reorder
    u = (T ./ scale);
    u = u(q_perm);

    fprintf('Initial condition: min T=%.1f K, max T=%.1f K\n', min(T), max(T));

    %% --- Coolant node mask (for per-step extraction audit) ---
    % Collect all nodes that touch a 'coolant'-labelled surface face.
    % Used to track mean temperature and net heat extraction at coolant walls.
    coolant_nodes = [];
    has_coolant_faces = isfield(mesh, 'coolant_mask') && any(mesh.coolant_mask);
    if isfield(simparams, 'T_coolant')
        T_coolant_target = simparams.T_coolant;
    else
        T_coolant_target = NaN;
    end
    if has_coolant_faces
        cool_surf = mesh.surf_faces(mesh.coolant_mask, :);
        coolant_nodes = unique(cool_surf(:));
        fprintf('Coolant audit: %d nodes touch coolant-labelled faces.  T_coolant target = %.1f K\n', ...
            numel(coolant_nodes), T_coolant_target);
    else
        fprintf('Coolant audit: no coolant-labelled surface faces found — extraction tracking disabled.\n');
    end

    %% --- Pre-solve power budget at T_init ---
    % Net power into solid = sum(f_conv) - sum(K_conv*T)  (W)
    % Positive = net heat input to solid; negative = net extraction from solid.
    % Evaluating at T_init before any time stepping gives an immediate
    % sanity check: if Q_net_coolant is near zero, the coolant BC is not active.
    fprintf('--- Pre-solve power budget at T_init ---\n');
    Q_Kconv_T   = sum(K_conv * T);
    Q_net_total = sum(f_conv) - Q_Kconv_T;
    fprintf('  sum(f_conv)          = %+.4e W  (BC heat-source terms)\n', sum(f_conv));
    fprintf('  sum(K_conv * T_init) = %+.4e W  (BC heat-sink  terms)\n', Q_Kconv_T);
    fprintf('  Q_net into solid     = %+.4e W  (positive=heating, negative=net cooling)\n', Q_net_total);
    if has_coolant_faces && ~isempty(coolant_nodes)
        % Restricted to coolant nodes: positive = coolant is extracting heat (sink > source at those nodes)
        Q_cool_sink   = sum(K_conv(coolant_nodes, :) * T);
        Q_cool_source = sum(f_conv(coolant_nodes));
        Q_cool_net    = Q_cool_sink - Q_cool_source;   % positive means net extraction
        fprintf('  --- Coolant nodes only ---\n');
        fprintf('  Q_cool source (f term)    = %+.4e W\n', Q_cool_source);
        fprintf('  Q_cool sink   (K*T term)  = %+.4e W\n', Q_cool_sink);
        fprintf('  Q_cool net extraction     = %+.4e W  (positive = removing heat)\n', Q_cool_net);
        fprintf('  T_mean at coolant nodes   = %.2f K  (target T_coolant = %.2f K, delta = %+.2f K)\n', ...
            mean(T(coolant_nodes)), T_coolant_target, mean(T(coolant_nodes)) - T_coolant_target);
        % Check whether the coolant BC is actually assembled (hA nonzero),
        % independent of driving delta-T.  K_conv rows for coolant nodes
        % should have nonzero diagonal entries if h*area > 0.
        hA_diag = full(diag(K_conv));
        hA_cool = sum(hA_diag(coolant_nodes));
        if hA_cool < 1.0
            warning('solve_transient: coolant hA sum = %.2e W/K — near zero. Coolant BC may not be assembled correctly.', hA_cool);
        else
            fprintf('  Coolant hA sum            = %+.4e W/K  (BC is active)\n', hA_cool);
            if Q_cool_net < 1.0
                fprintf('  (Q_cool_net near zero because T_wall ~= T_coolant at t=0 -- expected)\n');
            end
        end
    end
    fprintf('-----------------------------------------\n');

    %% --- Pre-solve checks ---
    d_sc = full(diag(A_sc));
    fprintf('Pre-solve checks:\n');
    fprintf('  f_conv nonzero entries: %d\n',   sum(f_conv ~= 0));
    fprintf('  M_diag zeros:           %d\n',   sum(abs(M_diag) < 1e-15));
    fprintf('  M_diag min:             %.6e\n', min(abs(M_diag)));
    fprintf('  A_sys  diag range:      [%.3e, %.3e]\n', min(full(diag(A_sys))), max(full(diag(A_sys))));
    fprintf('  A_sc   diag range:      [%.3e, %.3e]\n', min(d_sc), max(d_sc));
    fprintf('  PCG tol=%.1e  maxit=%d  save_every=%.2fs\n', ...
        simparams.pcg_tol, simparams.pcg_maxit, simparams.save_every_s);
    drawnow;

    %% --- Helper: recover physical T from scaled, reordered u ---
    % u is reordered, scaled. T_phys = u(inv_perm) .* scale
    unscale = @(u) u(inv_perm) .* scale;

    %% --- Save t=0 ---
    T_hist(:,1) = single(T);
    q_hist(:,1) = single(f_conv - K_conv * T);
    t_hist(1)   = 0;
    saveIdx     = 2;

    %% --- Time loop ---
    fprintf('Starting transient solve: %d steps of dt=%.4f s...\n', timeSteps, simparams.dt);
    total_iters = 0;
    max_iters   = 0;
    tic;

    for step = 1:timeSteps

        % RHS in scaled+reordered space: S*M*S * u_old + dt * S*f
        rhs = M_sc_r .* u + f_rhs;

        % PCG on scaled system
        [u, pcg_flag, pcg_res, pcg_iter] = pcg( ...
            A_r, rhs, simparams.pcg_tol, simparams.pcg_maxit, ...
            LD, LDt, u);

        if pcg_flag ~= 0
            if step <= 3 || mod(step, reportStep) == 0
                fprintf('  [WARN] PCG step %d: flag=%d res=%.2e iters=%d\n', ...
                    step, pcg_flag, pcg_res, pcg_iter);
            end
        end

        total_iters = total_iters + pcg_iter;
        max_iters   = max(max_iters, pcg_iter);

        if step == 1
            T_phys = unscale(u);
            fprintf('  Step 1: T_max=%.2f  T_min=%.2f  PCG iters=%d  res=%.2e  NaN=%d\n', ...
                max(T_phys), min(T_phys), pcg_iter, pcg_res, sum(isnan(T_phys)));
            drawnow;
        end

        if mod(step, saveEvery) == 0 && saveIdx <= nSaved
            T_phys            = unscale(u);
            T_hist(:,saveIdx) = single(T_phys);
            q_hist(:,saveIdx) = single(f_conv - K_conv * T_phys);
            t_hist(saveIdx)   = step * simparams.dt;
            saveIdx           = saveIdx + 1;
        end

        if mod(step, reportStep) == 0
            T_phys      = unscale(u);
            Q_net_step  = sum(f_conv) - sum(K_conv * T_phys);   % W — net power into solid
            fprintf('  t = %6.1f s  |  T_max = %7.1f K  |  T_min = %6.1f K  |  Q_net = %+.3e W  |  PCG avg=%.1f max=%d  |  elapsed = %.1f s\n', ...
                step*simparams.dt, max(T_phys), min(T_phys), Q_net_step, ...
                total_iters/step, max_iters, toc);
            if has_coolant_faces && ~isempty(coolant_nodes)
                Q_cool_sink_step   = sum(K_conv(coolant_nodes, :) * T_phys);
                Q_cool_source_step = sum(f_conv(coolant_nodes));
                Q_cool_net_step    = Q_cool_sink_step - Q_cool_source_step;
                fprintf('             |  Coolant: T_mean_wall=%.1f K  (target=%.1f K, delta=%+.1f K)  Q_extract=%+.3e W\n', ...
                    mean(T_phys(coolant_nodes)), T_coolant_target, ...
                    mean(T_phys(coolant_nodes)) - T_coolant_target, Q_cool_net_step);
            end
            drawnow;
        end
    end

    %% --- Trim snapshots ---
    last   = saveIdx - 1;
    T_hist = T_hist(:, 1:last);
    q_hist = q_hist(:, 1:last);
    t_hist = t_hist(1:last);

    T_final = unscale(u);
    fprintf('Solve complete in %.1f s  |  PCG avg iters=%.1f  max=%d\n', ...
        toc, total_iters/timeSteps, max_iters);
end
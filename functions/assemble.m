function [K_cond, M_mass, K_conv, f_conv] = assemble(mesh, meshparams, simparams, materials)
% ASSEMBLE  Build FEA system matrices.
%   Assembles conductivity (K_cond), mass (M_mass), convection (K_conv)
%   matrices and convection load vector (f_conv).
%
%   Convective BCs:
%     - Inner faces : Bartz gas-side heat transfer
%     - Coolant     : Per-channel torus BC on interior tet faces within
%                     each channel's torus. Supports multiple channels per
%                     volume via arrays of D_c, R_c, x_c, V_c, h_coolant.
%     - Ambient     : Uniform convection on 'ambient'-labelled outer faces.
%                     Requires simparams.h_amb (W/m2K) and simparams.T_amb (K).
%     - Arc         : Uniform DC-arc heat flux on 'arc'-labelled faces.
%                     Requires simparams.q_arc (W/m2). Pure Neumann — adds
%                     to f_conv only, no K_conv contribution.

    if exist(meshparams.assembly_cache, 'file')
        fprintf('Loading cached assembly from %s\n', meshparams.assembly_cache);
        cached = load(meshparams.assembly_cache, 'K_cond', 'M_mass', 'K_conv', 'f_conv', 'cached_nNodes');
        if cached.cached_nNodes ~= size(mesh.node_m, 1)
            fprintf('Assembly cache stale (node count mismatch) — regenerating.\n');
        else
            K_cond = cached.K_cond;
            M_mass = cached.M_mass;
            K_conv = cached.K_conv;
            f_conv = cached.f_conv;
            fprintf('Loaded: K_cond nnz=%d, M_mass nnz=%d, K_conv nnz=%d\n', ...
                nnz(K_cond), nnz(M_mass), nnz(K_conv));
            if nnz(K_conv) == 0
                warning('assemble: cached K_conv is all-zero. If BCs are expected, delete %s and re-run.', meshparams.assembly_cache);
            end
            return;
        end
    end

    fprintf('No cached assembly found — assembling...\n');

    node_m = mesh.node_m;
    elem   = mesh.elem;
    nNodes = size(node_m, 1);
    nElem  = size(elem, 1);

    %% --- Pre-assembly validation ---
    elem_mat_d = double(mesh.elem_mat);   % cast int32 -> double for safe indexing

    unassigned = sum(elem_mat_d == 0);
    if unassigned > 0
        error('assemble: %d element(s) have elem_mat=0 (no material assigned).\n  Re-run setup_volumes and delete the mesh cache.', unassigned);
    end

    % Detect degenerate (zero-volume) elements — they produce NaN in K_cond
    % via singular G_local = [e1;e2;e3]\eye(3). Report and skip them.
    v1d = node_m(elem(:,1),:); v2d = node_m(elem(:,2),:);
    v3d = node_m(elem(:,3),:); v4d = node_m(elem(:,4),:);
    vols_all = abs(dot(v2d-v1d, cross(v3d-v1d, v4d-v1d, 2), 2)) / 6;
    degen_mask_e = vols_all < 1e-30;
    nDegen = sum(degen_mask_e);
    if nDegen > 0
        warning('assemble: %d degenerate (zero-volume) elements detected and skipped — check mesh quality.', nDegen);
    end

    %% --- K_cond and M_mass ---
    fprintf('Assembling K_cond and M_mass over %d tets (%d degenerate skipped)...\n', nElem, nDegen);
    tic;

    nEntries     = nElem * 16;
    Ki           = zeros(nEntries, 1);
    Kj           = zeros(nEntries, 1);
    Kv           = zeros(nEntries, 1);
    Mv           = zeros(nEntries, 1);
    progressStep = max(1, floor(nElem / 20));
    nFilled      = 0;   % tracks how many triplet slots have been written

    for e = 1:nElem
        if mod(e, progressStep) == 0
            fprintf('  K/M Assembly: %d%%\n', round(100*e/nElem));
        end

        if degen_mask_e(e); continue; end   % skip zero-volume tets

        mat_idx = elem_mat_d(e);
        k   = materials(mat_idx).k;
        rho = materials(mat_idx).rho;
        cp  = materials(mat_idx).cp;

        idx = elem(e, 1:4);
        v   = node_m(idx, :);

        e1 = v(2,:) - v(1,:);
        e2 = v(3,:) - v(1,:);
        e3 = v(4,:) - v(1,:);

        A = [e1; e2; e3];
        V = abs(det(A)) / 6;

        if V < 1e-30; continue; end   % extra guard (catches fp edge cases)

        G_local = A \ eye(3);
        G       = [-sum(G_local,2)'; G_local'];

        Ke = k * V * (G * G');
        Me = rho * cp * V / 4;

        rows = idx([1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4]);
        cols = idx([1,2,3,4,1,2,3,4,1,2,3,4,1,2,3,4]);
        slot = nFilled + (1:16);
        nFilled = nFilled + 16;

        Ki(slot) = rows;
        Kj(slot) = cols;
        Kv(slot) = Ke(:);
        Mv(slot) = Me * reshape(eye(4), [], 1);
    end

    % Trim to filled entries — skipped elements leave trailing zeros in the
    % pre-allocated arrays; sparse() rejects index 0.
    Ki = Ki(1:nFilled);
    Kj = Kj(1:nFilled);
    Kv = Kv(1:nFilled);
    Mv = Mv(1:nFilled);

    K_cond = sparse(Ki, Kj, Kv, nNodes, nNodes);
    M_mass = sparse(Ki, Kj, Mv, nNodes, nNodes);
    fprintf('K_cond and M_mass complete in %.1f s.\n', toc);

    %% --- Shared setup for convective BC assembly ---
    Ki_conv = [];
    Kj_conv = [];
    Kv_conv = [];
    f_conv  = zeros(nNodes, 1);

    local_i = [1,1,1, 2,2,2, 3,3,3];
    local_j = [1,2,3, 1,2,3, 1,2,3];
    scale   = [2,1,1, 1,2,1, 1,1,2];

    %% --- Bartz gas-side BC (inner faces) ---
    fprintf('Assembling Bartz BC over %d inner faces...\n', sum(mesh.inner_mask));
    tic;

    conv_face_centroids = mesh.face_centroids(mesh.inner_mask, :) / 1000;  % mm -> m
    h_g_vec    = bartz(conv_face_centroids, simparams);
    conv_faces = mesh.surf_faces(mesh.inner_mask, :);
    nConv      = size(conv_faces, 1);

    v1 = node_m(conv_faces(:,1), :);
    v2 = node_m(conv_faces(:,2), :);
    v3 = node_m(conv_faces(:,3), :);
    areas = 0.5 * vecnorm(cross(v2-v1, v3-v1, 2), 2, 2);

    fce_scale = h_g_vec .* simparams.T_gas / 3 .* areas;

    f_conv = f_conv + accumarray([conv_faces(:,1); conv_faces(:,2); conv_faces(:,3)], ...
        repmat(fce_scale, 3, 1), [nNodes, 1]);

    nE = nConv * 9;
    Ki_b = zeros(nE,1); Kj_b = zeros(nE,1); Kv_b = zeros(nE,1);
    for d = 1:9
        slot = (d-1)*nConv + (1:nConv);
        Ki_b(slot) = conv_faces(:, local_i(d));
        Kj_b(slot) = conv_faces(:, local_j(d));
        Kv_b(slot) = h_g_vec / 12 .* scale(d) .* areas;
    end
    Ki_conv = [Ki_conv; Ki_b];
    Kj_conv = [Kj_conv; Kj_b];
    Kv_conv = [Kv_conv; Kv_b];
    fprintf('Bartz BC complete in %.1f s. Inner area: %.6f m2\n', toc, sum(areas));

    %% --- Coolant BC (multi-channel torus, interior tet faces) ---
    nVol = length(mesh.volumes);

    % All tet faces including interior — built once, reused for all volumes
    % Each tet contributes 4 faces; face i belongs to tet ceil(i/4)
    all_faces = [elem(:,[1,2,3]); elem(:,[1,2,4]); ...
                 elem(:,[1,3,4]); elem(:,[2,3,4])];
    tet_of_face = repmat((1:nElem)', 4, 1);   % tet index for each face row

    % Face centroids in mm — used for torus distance test
    all_centroids_mm = (mesh.node(all_faces(:,1),:) + ...
                        mesh.node(all_faces(:,2),:) + ...
                        mesh.node(all_faces(:,3),:)) / 3;

    R_all = sqrt(all_centroids_mm(:,2).^2 + all_centroids_mm(:,3).^2);  % radial distance (mm)

    for v = 1:nVol
        vol = mesh.volumes(v);
        if ~vol.coolant; continue; end

        nChannels = length(vol.x_c);
        mat_idx   = vol.material;
        fprintf('Assembling coolant BC — Vol %d (%s): %d channel(s)...\n', ...
            v, materials(mat_idx).name, nChannels);
        tic;

        % Only consider faces belonging to this volume's elements
        v_id = mesh.volumes(v).id;
        vol_face_mask = mesh.elem_vol(tet_of_face) == v_id;

        for c = 1:nChannels
            % Torus distance: sqrt((x - x_c)^2 + (R - R_c)^2) <= D_c/2
            dx      = all_centroids_mm(:,1) - vol.x_c(c);
            dr      = R_all                 - vol.R_c(c);
            d_torus = sqrt(dx.^2 + dr.^2);

            chan_mask  = vol_face_mask & (d_torus <= vol.D_c(c) / 2);
            cool_faces = all_faces(chan_mask, :);
            nCool      = size(cool_faces, 1);

            if nCool == 0
                warning('assemble: channel %d of volume %d found no faces — check x_c=%.1f, R_c=%.1f, D_c=%.1f', ...
                    c, v, vol.x_c(c), vol.R_c(c), vol.D_c(c));
                continue;
            end

            % Face areas (m2)
            p1 = node_m(cool_faces(:,1), :);
            p2 = node_m(cool_faces(:,2), :);
            p3 = node_m(cool_faces(:,3), :);
            areas_c = 0.5 * vecnorm(cross(p2-p1, p3-p1, 2), 2, 2);

            h_c   = vol.h_coolant(c);
            h_vec = h_c * ones(nCool, 1);

            % f_conv contribution
            fce_scale = h_vec .* vol.T_coolant / 3 .* areas_c;
            f_conv = f_conv + accumarray( ...
                [cool_faces(:,1); cool_faces(:,2); cool_faces(:,3)], ...
                repmat(fce_scale, 3, 1), [nNodes, 1]);

            % K_conv contribution
            nE = nCool * 9;
            Ki_c = zeros(nE,1); Kj_c = zeros(nE,1); Kv_c = zeros(nE,1);
            for d = 1:9
                slot = (d-1)*nCool + (1:nCool);
                Ki_c(slot) = cool_faces(:, local_i(d));
                Kj_c(slot) = cool_faces(:, local_j(d));
                Kv_c(slot) = h_vec / 12 .* scale(d) .* areas_c;
            end
            Ki_conv = [Ki_conv; Ki_c];
            Kj_conv = [Kj_conv; Kj_c];
            Kv_conv = [Kv_conv; Kv_c];

            fprintf('  Channel %d: x_c=%.1fmm R_c=%.1fmm D_c=%.1fmm | %d faces, h=%.1f W/m2K, area=%.6f m2\n', ...
                c, vol.x_c(c), vol.R_c(c), vol.D_c(c), nCool, h_c, sum(areas_c));
        end

        fprintf('Coolant BC Vol %d complete in %.1f s.\n', v, toc);
    end

    K_conv = sparse(Ki_conv, Kj_conv, Kv_conv, nNodes, nNodes);

    %% --- Meshed coolant BC ('coolant'-labelled surface faces) ---
    % Robin BC applied to faces the user has labelled 'coolant' in the
    % region classifier.  h is computed automatically from mesh geometry
    % via coolant_h_from_mesh() — no manual h entry required.
    %
    % Requires in simparams:
    %   .T_coolant      — bulk coolant temperature (K)
    %   .coolant_fluid  — index into materials[] of the coolant fluid
    % AND one of:
    %   .V_coolant      — bulk flow velocity (m/s), applied uniformly to all
    %                     channel components.  Set to 0 to disable.
    %   .mdot_coolant   — total mass flow rate (kg/s).  Per-component velocity
    %                     is derived from continuity: V = mdot/(rho*A_cross).
    %                     Takes precedence over V_coolant if both are set.
    %
    % This is independent of the simulated torus channels above — both can
    % be active simultaneously on different volumes/faces.
    has_V    = isfield(simparams, 'V_coolant')    && simparams.V_coolant    > 0;
    has_mdot = isfield(simparams, 'mdot_coolant') && simparams.mdot_coolant > 0;
    has_cool_faces = isfield(mesh, 'coolant_mask') && any(mesh.coolant_mask);

    if (has_V || has_mdot) && has_cool_faces

        fprintf('Assembling meshed coolant BC over %d faces...\n', sum(mesh.coolant_mask));
        tic;

        cool_m_faces = mesh.surf_faces(mesh.coolant_mask, :);
        nCoolM       = size(cool_m_faces, 1);

        % --- Build flow_spec for coolant_h_from_mesh ---
        % mdot_coolant takes precedence over V_coolant when both are set.
        fluid_mat = materials(simparams.coolant_fluid);
        flow_spec = struct();
        if has_mdot
            flow_spec.mdot_coolant = simparams.mdot_coolant;
        else
            flow_spec.V_coolant = simparams.V_coolant;
        end
        if isfield(simparams, 'coolant_bc')
            flow_spec.coolant_bc = simparams.coolant_bc;
        end

        % --- Auto-compute h per connected channel component ---
        h_vec_cm  = coolant_h_from_mesh(cool_m_faces, mesh.node, ...
                        flow_spec, fluid_mat);

        % --- Audit h distribution before committing ---
        n_zero_h = sum(h_vec_cm == 0);
        fprintf('  [COOLANT AUDIT] h_vec_cm: min=%.1f  max=%.1f  mean=%.1f  zero-faces=%d/%d\n', ...
            min(h_vec_cm), max(h_vec_cm), mean(h_vec_cm), n_zero_h, nCoolM);
        if n_zero_h == nCoolM
            warning('assemble: ALL meshed-coolant faces have h=0 — coolant BC will have no effect. Check coolant_h_from_mesh slice.');
        elseif n_zero_h > 0
            warning('assemble: %d/%d meshed-coolant faces have h=0 — those components failed the phi-slice.', n_zero_h, nCoolM);
        end

        % Face areas (m^2)
        v1 = mesh.node_m(cool_m_faces(:,1), :);
        v2 = mesh.node_m(cool_m_faces(:,2), :);
        v3 = mesh.node_m(cool_m_faces(:,3), :);
        areas_cm = 0.5 * vecnorm(cross(v2-v1, v3-v1, 2), 2, 2);

        T_cm = simparams.T_coolant;

        % Snapshot K_conv nnz and f_conv sum before adding coolant contribution
        nnz_Kconv_before   = nnz(K_conv);
        fconv_sum_before   = sum(f_conv);

        % f_conv contribution
        fce_scale_cm = h_vec_cm .* T_cm / 3 .* areas_cm;
        f_conv = f_conv + accumarray( ...
            [cool_m_faces(:,1); cool_m_faces(:,2); cool_m_faces(:,3)], ...
            repmat(fce_scale_cm, 3, 1), [nNodes, 1]);

        % K_conv contribution
        nE_cm  = nCoolM * 9;
        Ki_cm  = zeros(nE_cm, 1);
        Kj_cm  = zeros(nE_cm, 1);
        Kv_cm  = zeros(nE_cm, 1);
        for d = 1:9
            slot = (d-1)*nCoolM + (1:nCoolM);
            Ki_cm(slot) = cool_m_faces(:, local_i(d));
            Kj_cm(slot) = cool_m_faces(:, local_j(d));
            Kv_cm(slot) = h_vec_cm / 12 .* scale(d) .* areas_cm;
        end

        K_cool_m = sparse(Ki_cm, Kj_cm, Kv_cm, nNodes, nNodes);
        K_conv   = K_conv + K_cool_m;

        % --- Post-assembly audit ---
        % Evaluate instantaneous net coolant power at T = T_coolant (pure extraction case)
        % and at T = T_init (realistic first-step estimate).
        % Net power INTO solid from coolant Robin BC = f_cool - K_cool*T
        % At T = T_cool: net = 0 (equilibrium).  At T > T_cool: net < 0 (extracting heat).
        T_init_vec = zeros(nNodes, 1);
        for vi = 1:length(mesh.volumes)
            v_id_i        = mesh.volumes(vi).id;
            vol_elem_mask_i = (mesh.elem_vol == v_id_i);
            vol_nodes_i   = unique(mesh.elem(vol_elem_mask_i, :));
            T_init_vec(vol_nodes_i) = mesh.volumes(vi).T_init;
        end
        f_cool_contrib = f_conv - fconv_sum_before * (f_conv * 0 + 1);  % delta f only
        % Simpler: just use the sparse K_cool_m we just built
        f_cool_vec = accumarray( ...
            [cool_m_faces(:,1); cool_m_faces(:,2); cool_m_faces(:,3)], ...
            repmat(fce_scale_cm, 3, 1), [nNodes, 1]);
        Q_cool_input    = sum(f_cool_vec);                          % W — heat input term (h*T_cool*A)
        Q_cool_extract  = sum(K_cool_m * T_init_vec);              % W — extraction term (h*T_wall*A) at T_init
        Q_cool_net_init = Q_cool_input - Q_cool_extract;           % W — net at T=T_init; negative = extracting

        fprintf('Meshed coolant BC complete in %.1f s.\n', toc);
        fprintf('  h range=[%.1f, %.1f] W/m2K  T_coolant=%.1f K  area=%.6f m2\n', ...
            min(h_vec_cm), max(h_vec_cm), T_cm, sum(areas_cm));
        fprintf('  K_conv nnz: %d -> %d  (delta=%d)\n', nnz_Kconv_before, nnz(K_conv), nnz(K_conv)-nnz_Kconv_before);
        fprintf('  f_conv sum: %.4e -> %.4e  (delta=%.4e W·K)\n', fconv_sum_before, sum(f_conv), sum(f_conv)-fconv_sum_before);
        fprintf('  [COOLANT POWER AUDIT at T_init]\n');
        fprintf('    Q_input  (h*T_cool*A)  = %+.2f W   (heat source term)\n',  Q_cool_input);
        fprintf('    Q_extract(h*T_wall*A)  = %+.2f W   (heat sink term at T_init)\n', Q_cool_extract);
        fprintf('    Q_net                  = %+.2f W   (negative = net extraction from solid)\n', Q_cool_net_init);
        % Check BC assembly via hA, not Q at T_init.
        % Q=0 is expected when T_init == T_coolant; hA=0 means the BC is broken.
        hA_cool = sum(full(diag(K_cool_m)));
        if hA_cool < 1.0
            warning('assemble: coolant hA sum = %.2e W/K — near zero. Coolant BC may not be assembled correctly.', hA_cool);
        else
            fprintf('    hA_cool (sanity)       = %+.4e W/K  (BC is active)\n', hA_cool);
            if Q_cool_net_init >= 0
                fprintf('    (Q_net >= 0 because T_init ~= T_coolant at assembly time -- expected)\n');
            end
        end
    else
        if ~has_V && ~has_mdot
            fprintf('Meshed coolant BC: skipped (neither V_coolant nor mdot_coolant set).\n');
        elseif ~has_cool_faces
            fprintf('Meshed coolant BC: skipped (no faces labelled ''coolant'').\n');
        end
    end

    %% --- Ambient convection BC (outer-facing 'ambient' faces) ---
    % Robin BC: q = h_amb * (T_amb - T)
    % Contributes to both K_conv (h*area/12 * [2 1 1; 1 2 1; 1 1 2]) and
    % f_conv (h*T_amb*area/3 per node).
    if isfield(simparams, 'h_amb') && simparams.h_amb > 0 && ...
       isfield(mesh, 'ambient_mask') && any(mesh.ambient_mask)

        fprintf('Assembling ambient convection BC...\n');
        tic;

        amb_faces = mesh.surf_faces(mesh.ambient_mask, :);
        nAmb      = size(amb_faces, 1);

        v1 = mesh.node_m(amb_faces(:,1), :);
        v2 = mesh.node_m(amb_faces(:,2), :);
        v3 = mesh.node_m(amb_faces(:,3), :);
        areas_a = 0.5 * vecnorm(cross(v2-v1, v3-v1, 2), 2, 2);

        h_a     = simparams.h_amb;
        T_a     = simparams.T_amb;
        h_vec_a = h_a * ones(nAmb, 1);

        % f_conv contribution
        fce_scale_a = h_vec_a .* T_a / 3 .* areas_a;
        f_conv = f_conv + accumarray( ...
            [amb_faces(:,1); amb_faces(:,2); amb_faces(:,3)], ...
            repmat(fce_scale_a, 3, 1), [nNodes, 1]);

        % K_conv contribution
        nE_a = nAmb * 9;
        Ki_a = zeros(nE_a,1); Kj_a = zeros(nE_a,1); Kv_a = zeros(nE_a,1);
        for d = 1:9
            slot = (d-1)*nAmb + (1:nAmb);
            Ki_a(slot) = amb_faces(:, local_i(d));
            Kj_a(slot) = amb_faces(:, local_j(d));
            Kv_a(slot) = h_vec_a / 12 .* scale(d) .* areas_a;
        end

        K_amb   = sparse(Ki_a, Kj_a, Kv_a, nNodes, nNodes);
        K_conv  = K_conv + K_amb;

        fprintf('Ambient BC complete in %.1f s.  h=%.2f W/m2K  T_amb=%.1f K  area=%.6f m2\n', ...
            toc, h_a, T_a, sum(areas_a));
    else
        if ~isfield(simparams, 'h_amb') || simparams.h_amb == 0
            fprintf('Ambient BC: skipped (simparams.h_amb not set or zero).\n');
        elseif ~isfield(mesh, 'ambient_mask') || ~any(mesh.ambient_mask)
            fprintf('Ambient BC: skipped (no faces labelled ''ambient'').\n');
        end
    end

    %% --- DC arc flux BC ('arc' faces) ---
    % Pure Neumann: q_arc (W/m2) deposited uniformly over each arc face.
    % Adds q_arc * area / 3 to each of the three face nodes.
    % No K_conv contribution — the arc input is independent of temperature.
    if isfield(simparams, 'q_arc') && simparams.q_arc ~= 0 && ...
       isfield(mesh, 'arc_mask') && any(mesh.arc_mask)

        fprintf('Assembling DC arc flux BC...\n');
        tic;

        arc_faces = mesh.surf_faces(mesh.arc_mask, :);
        nArc      = size(arc_faces, 1);

        v1 = mesh.node_m(arc_faces(:,1), :);
        v2 = mesh.node_m(arc_faces(:,2), :);
        v3 = mesh.node_m(arc_faces(:,3), :);
        areas_arc = 0.5 * vecnorm(cross(v2-v1, v3-v1, 2), 2, 2);

        fce_scale_arc = simparams.q_arc / 3 .* areas_arc;
        f_conv = f_conv + accumarray( ...
            [arc_faces(:,1); arc_faces(:,2); arc_faces(:,3)], ...
            repmat(fce_scale_arc, 3, 1), [nNodes, 1]);

        fprintf('Arc BC complete in %.1f s.  q_arc=%.2f W/m2  area=%.6f m2  total power=%.2f W\n', ...
            toc, simparams.q_arc, sum(areas_arc), simparams.q_arc * sum(areas_arc));
    else
        if ~isfield(simparams, 'q_arc') || simparams.q_arc == 0
            fprintf('Arc BC: skipped (simparams.q_arc not set or zero).\n');
        elseif ~isfield(mesh, 'arc_mask') || ~any(mesh.arc_mask)
            fprintf('Arc BC: skipped (no faces labelled ''arc'').\n');
        end
    end

    %% --- Sanity checks ---
    fprintf('K_cond nnz = %d\n', nnz(K_cond));
    fprintf('M_mass nnz = %d\n', nnz(M_mass));
    fprintf('K_conv nnz = %d\n', nnz(K_conv));

    nan_K = nnz(isnan(K_cond));
    nan_M = nnz(isnan(M_mass));
    nan_f = sum(isnan(f_conv));
    if nan_K > 0 || nan_M > 0 || nan_f > 0
        error('assemble: NaNs detected — K_cond:%d  M_mass:%d  f_conv:%d.\n  Check mesh for degenerate elements and that all elem_mat are assigned.', ...
            nan_K, nan_M, nan_f);
    end
    if nnz(K_conv) == 0
        warning('assemble: K_conv is all-zero. Verify inner_mask/ambient_mask are non-empty and simparams.h_amb > 0.');
    end
    if all(f_conv == 0)
        warning('assemble: f_conv is all-zero. No convective load applied.');
    end

    cached_nNodes = nNodes;
    save(meshparams.assembly_cache, 'K_cond', 'M_mass', 'K_conv', 'f_conv', 'cached_nNodes', '-v7.3');
    fprintf('Assembly cached to %s\n', meshparams.assembly_cache);
end
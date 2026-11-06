function h_vec = coolant_h_from_mesh(cool_faces, node_mm, flow_spec, fluid_mat)
% COOLANT_H_FROM_MESH  Compute per-face Dittus-Boelter h for meshed coolant
%   channels whose flow is circumferential around the engine X axis.
%
%   Cross-section extraction strategy
%   ----------------------------------
%   The boundary edges of the coolant surface are separated into individual
%   closed loops.  For a typical manifold-plus-C-loop geometry these loops
%   are:
%     - Pairs of rim loops bounding the manifold cross-section (same mean X
%       and R, opposite winding directions, 14-30 edges each).
%     - Small interface-cut loops where C-channels meet other surfaces
%       (few edges, different R from manifold rims — ignored for D_h).
%
%   Algorithm:
%     1. Find all boundary edges (appear in exactly one triangle).
%     2. Chain them into individual closed loops via node-sharing BFS.
%     3. Cluster loops by (mean_X, mean_R).  Loops within X_tol and R_tol
%        of each other form a pair — each pair represents one manifold
%        cross-section viewed from opposite winding directions.
%     4. For each manifold pair, run shoelace on one loop to get A_cross,
%        sum 3D edge lengths of one loop for P_cross, then D_h = 4A/P.
%     5. Assign that D_h (and derived h) uniformly to every face in the
%        connected component.  All manifold pairs in one component are
%        assumed to share the same cross-section shape.
%
%   Flow velocity
%   -------------
%   flow_spec.V_coolant    — uniform bulk velocity (m/s) for all components.
%   flow_spec.mdot_coolant — mass flow rate (kg/s); per-component velocity
%                            derived from continuity: V = mdot/(rho*A_cross).
%                            Takes precedence over V_coolant if both set.
%
%   Inputs
%   ------
%   cool_faces  - nFaces x 3    face connectivity (indices into node_mm)
%   node_mm     - nAllNodes x 3 node coordinates (mm)
%   flow_spec   - struct: .V_coolant (m/s)  OR  .mdot_coolant (kg/s)
%   fluid_mat   - struct: rho (kg/m3), mu (Pa.s), k (W/mK), Pr
%
%   Output
%   ------
%   h_vec       - nFaces x 1    convective coefficient (W/m^2K) per face

    nFaces = size(cool_faces, 1);
    h_vec  = zeros(nFaces, 1);

    use_mdot = isfield(flow_spec, 'mdot_coolant') && flow_spec.mdot_coolant > 0;
    if use_mdot
        mdot = flow_spec.mdot_coolant;
        fprintf('coolant_h_from_mesh: using mdot=%.4f kg/s (per-component V from continuity).\n', mdot);
    else
        V_fixed = flow_spec.V_coolant;
        fprintf('coolant_h_from_mesh: using fixed V=%.2f m/s for all components.\n', V_fixed);
    end

    %% --- Connected components ---
    comp  = connected_components(cool_faces, nFaces);
    nComp = max(comp);
    fprintf('coolant_h_from_mesh: %d connected coolant component(s).\n', nComp);

    rho = fluid_mat.rho;
    mu  = fluid_mat.mu;
    k   = fluid_mat.k;
    Pr  = fluid_mat.Pr;

    if Pr < 0.6 || Pr > 160
        warning('coolant_h_from_mesh: Pr=%.2f outside Dittus-Boelter valid range [0.6, 160].', Pr);
    end

    %% --- Pass 1: extract cross-section geometry for all components ---
    % Must complete before computing velocity, because the area-ratio
    % allocation needs A_total = sum of all component cross-section areas.
    comp_A    = zeros(nComp, 1);   % cross-section area (m^2) per component
    comp_P    = zeros(nComp, 1);   % wetted perimeter (m) per component
    comp_ok   = false(nComp, 1);   % extraction succeeded flag

    for c = 1:nComp
        face_idx = find(comp == c);
        fv       = cool_faces(face_idx, :);
        node_idx = unique(fv(:));

        cx = node_mm(node_idx, 1);
        cr = sqrt(node_mm(node_idx, 2).^2 + node_mm(node_idx, 3).^2);

        fprintf('  Component %d: %d faces  X=[%.2f, %.2f]mm  R=[%.2f, %.2f]mm\n', ...
            c, numel(face_idx), min(cx), max(cx), min(cr), max(cr));

        [A_cross_m2, P_cross_m, ok] = cross_section_from_loops(fv, node_mm);

        if ~ok
            warning('coolant_h_from_mesh: component %d — cross-section extraction failed, skipping.', c);
            continue;
        end
        if A_cross_m2 < 1e-12
            warning('coolant_h_from_mesh: component %d — degenerate cross-section (A=%.2e m2), skipping.', c, A_cross_m2);
            continue;
        end
        if P_cross_m < 1e-9
            warning('coolant_h_from_mesh: component %d — degenerate perimeter (P=%.2e m), skipping.', c, P_cross_m);
            continue;
        end

        comp_A(c)  = A_cross_m2;
        comp_P(c)  = P_cross_m;
        comp_ok(c) = true;
    end

    %% --- Velocity from total area (mdot case) or fixed value ---
    % Area-ratio allocation: mdot_i = mdot_total * (A_i / A_total)
    % Per-component velocity: V_i = mdot_i / (rho * A_i)
    %                              = mdot_total * (A_i/A_total) / (rho * A_i)
    %                              = mdot_total / (rho * A_total)
    %
    % The area ratio cancels — all components get the same velocity.
    % This is the physically correct result for parallel channels fed from
    % the same pressure header: equal pressure drop forces equal velocity
    % when channels have the same length and friction factor.
    %
    % A_total is the sum of cross-section areas of all SUCCESSFUL components
    % only — failed components carry no flow.
    if use_mdot
        A_total = sum(comp_A(comp_ok));
        if A_total < 1e-12
            warning('coolant_h_from_mesh: total cross-section area is zero — cannot compute velocity.');
            return;
        end
        V_shared = mdot / (rho * A_total);
        fprintf('coolant_h_from_mesh: mdot=%.4f kg/s  A_total=%.4f mm2  V=%.3f m/s (shared across all components)\n', ...
            mdot, A_total*1e6, V_shared);
        fprintf('  Area-ratio allocation: mdot_i = mdot * A_i/A_total  =>  V_i = V (same for all)\n');
        fprintf('  %-12s  %-10s  %-10s  %-10s\n', 'Component', 'A (mm2)', 'mdot (g/s)', 'V (m/s)');
        for c = 1:nComp
            if ~comp_ok(c); continue; end
            mdot_i = mdot * comp_A(c) / A_total;
            fprintf('  %-12d  %-10.4f  %-10.2f  %-10.3f\n', c, comp_A(c)*1e6, mdot_i*1000, V_shared);
        end
    end

    %% --- Dirichlet penalty mode ---
    % When coolant_bc = 'dirichlet', skip Gnielinski entirely.
    % Return a large penalty h that forces T_wall -> T_coolant via the
    % existing Robin BC machinery without any structural changes.
    % NOTE: factorize.m's Jacobi diagonal scaling brings the diagonal to
    % O(1), but it does NOT protect PCG/ichol from a penalty that's
    % disproportionately large vs. K_cond -- an oversized penalty still
    % starves the off-diagonal conduction coupling and degrades the
    % preconditioner (see sizing rationale below). Keep h_penalty within
    % a few orders of magnitude of the system's other coefficients.
    use_dirichlet = isfield(flow_spec, 'coolant_bc') && ...
                    strcmpi(flow_spec.coolant_bc, 'dirichlet');

    if use_dirichlet
        % Penalty value: large enough to clamp T_wall to within a fraction
        % of a Kelvin of T_coolant, but NOT so large it wrecks the
        % conditioning of A_sys = M_mass + dt*(K_cond + K_conv).
        %
        % 1e9 W/m2K creates a >1e6:1 diagonal spread against typical thin
        % copper-wall K_cond terms (O(1e2-1e4) W/K). After factorize.m's
        % Jacobi scaling, that leaves the coolant node's coupling to its
        % conduction neighbors at O(1e-6) relative magnitude or smaller,
        % which ichol's droptol (default 1e-4) then drops from the
        % preconditioner. PCG still solves the true system, but with a
        % preconditioner blind to that coupling it under-converges near
        % the coolant boundary each step (watch for pcg_flag~=0 warnings)
        % -- producing a smeared, too-cold result across the whole part
        % instead of a clean local clamp with a real gradient elsewhere.
        %
        % 1e6 W/m2K is still ~20-200x any physically realistic liquid
        % coolant h (typically 5e3-5e4 W/m2K), so it clamps T_wall to
        % within well under 1 K of T_coolant for realistic heat fluxes,
        % while keeping the diagonal spread against K_cond in the
        % 1e2-1e4:1 range -- well inside what ichol/PCG here handle
        % cleanly (see the ambient/Bartz h ranges already flowing through
        % this same assembly without issue).
        h_penalty = 1e6;   % W/m^2K
        h_vec(:)  = h_penalty;
        fprintf('coolant_h_from_mesh: Dirichlet mode — all %d faces set to h_penalty=%.2e W/m^2K\n', ...
            nFaces, h_penalty);
        return;
    end

    %% --- Pass 2: compute h for each successful component ---
    for c = 1:nComp
        if ~comp_ok(c); continue; end

        A_cross_m2 = comp_A(c);
        P_cross_m  = comp_P(c);
        D_h        = 4 * A_cross_m2 / P_cross_m;

        if use_mdot
            V = V_shared;
        else
            V = V_fixed;
        end

        Re = rho * V * D_h / mu;

        if Re < 4000
            warning('coolant_h_from_mesh: component %d Re=%.0f — below turbulent threshold (Re<4000), results unreliable.', c, Re);
        elseif Re < 10000
            warning('coolant_h_from_mesh: component %d Re=%.0f — transitional regime (4000<Re<10000), approximate.', c, Re);
        end

        Nu = 0.023 * Re^0.8 * Pr^0.4;
        h  = Nu * k / D_h;

        fprintf('  Component %d: A=%.4f mm2  P=%.3f mm  D_h=%.3fmm  V=%.3f m/s  Re=%.0f  Nu=%.1f  h=%.1f W/m^2K\n', ...
            c, A_cross_m2*1e6, P_cross_m*1000, D_h*1000, V, Re, Nu, h);

        face_idx        = find(comp == c);
        h_vec(face_idx) = h;
    end

    n_zero = sum(h_vec == 0);
    if n_zero > 0
        warning('coolant_h_from_mesh: %d/%d faces have h=0 (their component failed).', n_zero, nFaces);
    end
end


% =========================================================================
%  CROSS_SECTION_FROM_LOOPS
%
%  Steps:
%    1. Find all boundary edges of the face patch (count == 1).
%    2. Chain them into individual closed loops via node-adjacency BFS.
%    3. Compute per-loop geometry: mean_X, mean_R, n_edges, total 3D length.
%    4. Pair loops: two loops are a manifold pair if they are close in (X,R)
%       AND have similar edge counts AND similar total lengths.
%       Tolerances are relative to each loop's own geometry, not absolute,
%       so the pairing is robust across different channel sizes and positions.
%    5. Loops that don't pair (interface cuts, cone contacts, etc.) are
%       reported and ignored for D_h purposes.
%    6. For each valid pair, compute A and P from loop 1.  Average A and P
%       across all pairs in the component — handles components with multiple
%       manifold cross-sections (inlet + outlet at different X positions).
%
%  Returns A (m^2), P (m), success flag.
% =========================================================================
function [A_m2, P_m, ok] = cross_section_from_loops(fv, node_mm)
    ok   = false;
    A_m2 = 0;
    P_m  = 0;

    %% Step 1 — boundary edges
    all_edges = sort([fv(:,[1,2]); fv(:,[2,3]); fv(:,[1,3])], 2);
    [uniq_edges, ~, ic] = unique(all_edges, 'rows', 'stable');
    edge_counts = accumarray(ic, 1);
    bnd_edges   = uniq_edges(edge_counts == 1, :);   % nBnd x 2

    nBnd = size(bnd_edges, 1);
    if nBnd == 0
        warning('cross_section_from_loops: no boundary edges — surface is a closed manifold.');
        return;
    end

    %% Step 2 — chain boundary edges into individual closed loops
    % Two edges are in the same loop if they share a node index.
    visited = false(nBnd, 1);
    loop_id = zeros(nBnd, 1);
    n_loops = 0;

    for seed = 1:nBnd
        if visited(seed); continue; end
        n_loops       = n_loops + 1;
        queue         = seed;
        head          = 1;
        visited(seed) = true;
        loop_id(seed) = n_loops;

        while head <= numel(queue)
            e  = queue(head);  head = head + 1;
            ea = bnd_edges(e, 1);
            eb = bnd_edges(e, 2);
            for f = 1:nBnd
                if visited(f); continue; end
                fa = bnd_edges(f, 1);  fb = bnd_edges(f, 2);
                if fa == ea || fa == eb || fb == ea || fb == eb
                    visited(f)    = true;
                    loop_id(f)    = n_loops;
                    queue(end+1)  = f; %#ok<AGROW>
                end
            end
        end
    end

    fprintf('    [cross-section] %d boundary edges -> %d loop(s)\n', nBnd, n_loops);

    %% Step 3 — per-loop geometry
    loop_mean_x   = zeros(n_loops, 1);
    loop_mean_r   = zeros(n_loops, 1);
    loop_n_edges  = zeros(n_loops, 1);
    loop_perim_mm = zeros(n_loops, 1);   % total 3D edge length (mm)

    for L = 1:n_loops
        emask  = (loop_id == L);
        ne     = bnd_edges(emask, :);
        n1     = ne(:,1);   n2 = ne(:,2);
        all_n  = [n1; n2];

        loop_mean_x(L)  = mean(node_mm(all_n, 1));
        loop_mean_r(L)  = mean(sqrt(node_mm(all_n,2).^2 + node_mm(all_n,3).^2));
        loop_n_edges(L) = sum(emask);

        dx = node_mm(n2,1)-node_mm(n1,1);
        dy = node_mm(n2,2)-node_mm(n1,2);
        dz = node_mm(n2,3)-node_mm(n1,3);
        loop_perim_mm(L) = sum(sqrt(dx.^2+dy.^2+dz.^2));

        fprintf('    Loop %d: %d edges  mean X=%.2fmm  mean R=%.2fmm  perim=%.2fmm\n', ...
            L, loop_n_edges(L), loop_mean_x(L), loop_mean_r(L), loop_perim_mm(L));
    end

    %% Step 4 — pair loops using relative tolerances
    %
    % Two loops are a manifold pair (two rims of the same channel opening)
    % when all three conditions hold:
    %
    %   (a) Close in X:  |dX| < tol_frac * mean_perim_mm
    %       The two rims of a channel opening should be at almost the same
    %       axial position.  Scaling by mean perimeter makes this relative
    %       to channel size — a large manifold ring can tolerate more absolute
    %       X spread than a small nozzle cooling tube.
    %
    %   (b) Close in R:  |dR| < tol_frac * mean_perim_mm
    %       Same reasoning for radial position.
    %
    %   (c) Similar perimeter: |dP|/mean_P < perim_frac
    %       The two rims of the same opening should have the same total 3D
    %       length.  This rejects accidental (X,R) proximity between rims
    %       of two different channels of different sizes — they will have
    %       different perimeters even if their mean positions happen to be close.
    %
    % tol_frac = 0.30: allows up to 30% of a channel circumference of
    % positional scatter before refusing to pair.  Generous enough for
    % rounded-trapezoidal or teardrop cross-sections where the two rims
    % may not be perfectly coplanar in (X,R), tight enough to reject
    % interface-cut loops that sit well away from the manifold.
    %
    % perim_frac = 0.15: two rims of the same opening should have perimeters
    % within 15% of each other.  Rims of different channels will typically
    % differ by much more.

    tol_frac   = 0.30;
    perim_frac = 0.15;

    paired    = false(n_loops, 1);
    pair_list = zeros(0, 2);

    %% Pass 1 — positional pairing (manifold rings: same opening, two winding dirs)
    % Both position AND perimeter must match.  This correctly pairs manifold
    % rim loops that sit at the same (X,R) location from opposite sides.
    for L1 = 1:n_loops
        if paired(L1); continue; end
        for L2 = L1+1:n_loops
            if paired(L2); continue; end

            mean_perim = (loop_perim_mm(L1) + loop_perim_mm(L2)) / 2;
            pos_tol    = tol_frac * mean_perim;

            dX = abs(loop_mean_x(L1)   - loop_mean_x(L2));
            dR = abs(loop_mean_r(L1)   - loop_mean_r(L2));
            dP = abs(loop_perim_mm(L1) - loop_perim_mm(L2)) / mean_perim;

            if dX < pos_tol && dR < pos_tol && dP < perim_frac
                paired(L1) = true;
                paired(L2) = true;
                pair_list(end+1,:) = [L1, L2]; %#ok<AGROW>
                fprintf('    Paired loops %d+%d (positional): dX=%.2f dR=%.2f mm  dP=%.1f%%\n', ...
                    L1, L2, dX, dR, dP*100);
                break;
            end
        end
    end

    %% Pass 2 — perimeter-only pairing (C-channels: inlet and outlet at different positions)
    % Two loops that are still unpaired after pass 1 but have matching
    % perimeters are the inlet and outlet ends of the same tube.  Position
    % is deliberately not checked here — a C-channel's two ends can be
    % anywhere on the surface relative to each other.
    % Only one loop of the pair is needed for D_h (both rims are identical
    % cross-sections), so pairing here is just bookkeeping to avoid using
    % the same rim twice.
    for L1 = 1:n_loops
        if paired(L1); continue; end
        for L2 = L1+1:n_loops
            if paired(L2); continue; end

            mean_perim = (loop_perim_mm(L1) + loop_perim_mm(L2)) / 2;
            dP = abs(loop_perim_mm(L1) - loop_perim_mm(L2)) / mean_perim;

            if dP < perim_frac
                paired(L1) = true;
                paired(L2) = true;
                pair_list(end+1,:) = [L1, L2]; %#ok<AGROW>
                fprintf('    Paired loops %d+%d (perimeter only): perim=%.2fmm  dP=%.1f%%  — C-channel ends\n', ...
                    L1, L2, mean_perim, dP*100);
                break;
            end
        end
    end

    % Any remaining unpaired loops are genuine interface cuts or anomalies
    for L = find(~paired)'
        fprintf('    Loop %d unpaired (X=%.2f R=%.2f perim=%.2f mm) — interface cut, ignored\n', ...
            L, loop_mean_x(L), loop_mean_r(L), loop_perim_mm(L));
    end

    % Handle the no-pairs case
    if isempty(pair_list)
        if n_loops == 1
            fprintf('    Single boundary loop — using directly.\n');
            pair_list = [1, 1];   % sentinel: "pair" with itself
        else
            warning('cross_section_from_loops: no loop pairs found after positional and perimeter passes.');
            return;
        end
    end

    %% Step 5 — detect revolution axis, then compute A and P for each pair
    %
    % The cross-section polygon must be projected into the plane perpendicular
    % to the channel's revolution axis.  Three cases:
    %
    %   XR — revolution axis is engine X (standard circumferential channel):
    %        Y and Z both vary.  Project into (X, R) where R=sqrt(Y^2+Z^2).
    %
    %   XZ — revolution axis is Y (torus axis points in Y, e.g. anode lines):
    %        All boundary nodes have Y~0 (symmetry plane cut).
    %        Project into (X, Z).
    %
    %   XY — revolution axis is Z:
    %        All boundary nodes have Z~0.
    %        Project into (X, Y).
    %
    % Detection: find which Cartesian coordinate has the smallest range
    % across all boundary nodes.  flat_tol=1mm separates "flat" from
    % "varying" — well above floating-point noise, well below any real
    % channel dimension.

    all_bnd_nodes = unique(bnd_edges(:));
    bx = node_mm(all_bnd_nodes, 1);
    by = node_mm(all_bnd_nodes, 2);
    bz = node_mm(all_bnd_nodes, 3);
    range_x = max(bx) - min(bx);
    range_y = max(by) - min(by);
    range_z = max(bz) - min(bz);
    flat_tol = 1.0;   % mm

    if range_y < flat_tol && range_z >= flat_tol
        proj_mode = 'XZ';
    elseif range_z < flat_tol && range_y >= flat_tol
        proj_mode = 'XY';
    else
        proj_mode = 'XR';
    end
    fprintf('    [cross-section] coord ranges: X=%.2f Y=%.2f Z=%.2f mm -> projection: %s\n', ...
        range_x, range_y, range_z, proj_mode);

    % For a uniform channel all pairs give the same A and P.
    % For a tapered channel the average gives the mean hydraulic diameter.
    n_pairs  = size(pair_list, 1);
    A_vals   = zeros(n_pairs, 1);
    P_vals   = zeros(n_pairs, 1);
    ok_flags = false(n_pairs, 1);

    for p = 1:n_pairs
        L = pair_list(p, 1);   % use loop 1 of each pair
        emask = (loop_id == L);
        ne    = bnd_edges(emask, :);
        n1    = ne(:,1);   n2 = ne(:,2);

        % Project boundary edge endpoints into cross-section plane (metres)
        switch proj_mode
            case 'XZ'
                u1 = node_mm(n1,1)/1000;   v1 = node_mm(n1,3)/1000;
                u2 = node_mm(n2,1)/1000;   v2 = node_mm(n2,3)/1000;
            case 'XY'
                u1 = node_mm(n1,1)/1000;   v1 = node_mm(n1,2)/1000;
                u2 = node_mm(n2,1)/1000;   v2 = node_mm(n2,2)/1000;
            otherwise   % XR
                u1 = node_mm(n1,1)/1000;   v1 = sqrt(node_mm(n1,2).^2+node_mm(n1,3).^2)/1000;
                u2 = node_mm(n2,1)/1000;   v2 = sqrt(node_mm(n2,2).^2+node_mm(n2,3).^2)/1000;
        end

        [ox, ov, chain_ok] = chain_edges(u1, v1, u2, v2);

        if ~chain_ok || numel(ox) < 3
            all_u = [u1; u2];  all_v = [v1; v2];
            try
                [~, hidx] = convhull(all_u, all_v);
                ox = all_u(hidx);  ov = all_v(hidx);
                fprintf('    Pair %d loop %d: edge chaining failed — convex-hull fallback.\n', p, L);
            catch
                fprintf('    Pair %d loop %d: convex hull also failed — skipping this pair.\n', p, L);
                continue;
            end
        end

        A_vals(p) = shoelace(ox, ov);

        % Wetted perimeter: 3D edge lengths (not projected — physical wall length)
        dx3 = node_mm(n2,1)-node_mm(n1,1);
        dy3 = node_mm(n2,2)-node_mm(n1,2);
        dz3 = node_mm(n2,3)-node_mm(n1,3);
        P_vals(p) = sum(sqrt(dx3.^2+dy3.^2+dz3.^2)) / 1000;   % mm->m

        ok_flags(p) = true;
        fprintf('    Pair %d (loop %d): A=%.4f mm2  P=%.4f mm  D_h=%.4f mm\n', ...
            p, L, A_vals(p)*1e6, P_vals(p)*1000, 4*A_vals(p)/P_vals(p)*1000);
    end

    if ~any(ok_flags)
        warning('cross_section_from_loops: all pairs failed cross-section extraction.');
        return;
    end

    % Average over successful pairs
    A_m2 = mean(A_vals(ok_flags));
    P_m  = mean(P_vals(ok_flags));

    if n_pairs > 1
        fprintf('    Averaged %d pairs: A=%.4f mm2  P=%.4f mm  D_h=%.4f mm\n', ...
            sum(ok_flags), A_m2*1e6, P_m*1000, 4*A_m2/P_m*1000);
    end

    ok = true;
end


% =========================================================================
%  CHAIN_EDGES — greedy walk ordering boundary edges into a polygon.
%  Two-stage tolerance: exact match first, nearest-neighbour fallback.
% =========================================================================
function [ox, or_, ok] = chain_edges(x1, r1, x2, r2)
    nEdges = numel(x1);
    used   = false(nEdges, 1);
    ox     = zeros(nEdges + 1, 1);
    or_    = zeros(nEdges + 1, 1);
    tol_ex = 1e-10;   % m — exact match
    tol_nn = 1e-4;    % m — nearest-neighbour fallback (~0.1 mm)

    ox(1)   = x1(1);  or_(1)  = r1(1);
    cur_x   = x1(1);  cur_r   = r1(1);
    used(1) = true;
    np      = 1;

    for step = 2:nEdges %#ok<FXSET>
        found = false;

        for e = 1:nEdges
            if used(e); continue; end
            if abs(x1(e)-cur_x) < tol_ex && abs(r1(e)-cur_r) < tol_ex
                cur_x = x2(e); cur_r = r2(e); used(e) = true; found = true; break;
            elseif abs(x2(e)-cur_x) < tol_ex && abs(r2(e)-cur_r) < tol_ex
                cur_x = x1(e); cur_r = r1(e); used(e) = true; found = true; break;
            end
        end

        if ~found
            best_d2 = inf;  best_e = 0;  best_flip = false;
            for e = 1:nEdges
                if used(e); continue; end
                d1 = (x1(e)-cur_x)^2 + (r1(e)-cur_r)^2;
                d2 = (x2(e)-cur_x)^2 + (r2(e)-cur_r)^2;
                if d1 < best_d2; best_d2 = d1; best_e = e; best_flip = false; end
                if d2 < best_d2; best_d2 = d2; best_e = e; best_flip = true;  end
            end
            if best_d2 < tol_nn^2 && best_e > 0
                e = best_e; used(e) = true;
                if best_flip; cur_x = x1(e); cur_r = r1(e);
                else;         cur_x = x2(e); cur_r = r2(e); end
                found = true;
            end
        end

        if ~found
            ox = ox(1:np); or_ = or_(1:np); ok = false; return;
        end
        np = np + 1;
        ox(np) = cur_x; or_(np) = cur_r;
    end

    ox = ox(1:np); or_ = or_(1:np); ok = true;
end


% =========================================================================
%  CONNECTED COMPONENTS  (BFS over shared triangle edges)
% =========================================================================
function comp = connected_components(faces, nFaces)
    edges        = sort([faces(:,[1,2]); faces(:,[2,3]); faces(:,[1,3])], 2);
    face_of_edge = repmat((1:nFaces)', 3, 1);
    [~, ~, ic]   = unique(edges, 'rows', 'stable');

    adj = cell(nFaces, 1);
    for e = 1:length(ic)
        f  = face_of_edge(e);
        nb = face_of_edge(ic == ic(e));
        nb(nb == f) = [];
        adj{f} = [adj{f}, nb'];
    end

    comp  = zeros(nFaces, 1, 'int32');
    label = 0;
    for seed = 1:nFaces
        if comp(seed) ~= 0; continue; end
        label      = label + 1;
        queue      = seed;
        head       = 1;
        comp(seed) = label;
        while head <= length(queue)
            f    = queue(head); head = head + 1;
            for nb = adj{f}
                if comp(nb) == 0
                    comp(nb)     = label;
                    queue(end+1) = nb; %#ok<AGROW>
                end
            end
        end
    end
end


% =========================================================================
%  SHOELACE  (polygon area, always positive)
% =========================================================================
function A = shoelace(x, y)
    n = numel(x);
    A = 0.5 * abs( sum(x(1:n-1).*y(2:n) - x(2:n).*y(1:n-1)) ...
                 + x(n)*y(1) - x(1)*y(n) );
end
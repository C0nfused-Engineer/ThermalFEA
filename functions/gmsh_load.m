function mesh = gmsh_load(meshparams)
% GMSH_LOAD  Mesh a STEP file and return mesh data with discovered volumes.
%
%   Assumes the STEP geometry is already cut to the desired symmetry fraction
%   in CAD. Gmsh meshes it as-is with no boolean operations.
%
%   Speed:
%     - HXT parallel Delaunay mesher (Algorithm3D=10)
%     - OptimizeNetgen disabled
%     - -nt uses all physical cores
%     - Verbosity -v 2
%     - Two-level cache: .msh skips Gmsh, .mat skips everything
%
%   Inputs
%   ------
%   meshparams.step_path     - path to STEP file
%   meshparams.gmsh_exe      - path to Gmsh executable
%   meshparams.mesh_cache    - path for cached .mat output
%   meshparams.gmsh_max_vol  - target element volume (mm^3)
%
%   Outputs — mesh struct
%   ----------------------
%   mesh.node           - nNodes x 3  node coordinates (mm)
%   mesh.node_m         - nNodes x 3  node coordinates (m)
%   mesh.elem           - nElem  x 4  tet connectivity
%   mesh.elem_vol       - nElem  x 1  volume index per element
%   mesh.elem_mat       - nElem  x 1  material index (zeros until set by setup_volumes)
%   mesh.surf_faces     - nFaces x 3  boundary face connectivity
%   mesh.face_normals   - nFaces x 3  outward unit normals
%   mesh.face_centroids - nFaces x 3  face centroids (mm)
%   mesh.f2t            - nFaces x 1  face -> tet index
%   mesh.inner_mask     - []  (populated later by mesh_classify)
%   mesh.outer_mask     - []  (populated later by mesh_classify)
%   mesh.angles         - []  (populated later by mesh_classify)
%   mesh.volumes(i)     - struct array, one entry per discovered volume:
%       .id                 - Gmsh volume index
%       .n_elem             - number of tetrahedra
%       .material           - [] until set by setup_volumes
%       .T_init             - [] until set by setup_volumes
%       .const_temp         - [] until set by setup_volumes
%       .coolant            - [] until set by setup_volumes
%       .coolant_material   - [] until set by setup_volumes
%       .T_coolant          - [] until set by setup_volumes
%       .V_c                - [] until set by setup_volumes
%       .D_c                - [] until set by setup_volumes
%       .R_c                - [] until set by setup_volumes
%       .x_c                - [] until set by setup_volumes
%       .h_coolant          - [] until set by setup_volumes

    MAX_VOL = 50;

    %% --- Level 1 cache: fully processed .mat ---
    if exist(meshparams.mesh_cache, 'file')
        fprintf('Loading cached mesh from %s\n', meshparams.mesh_cache);
        s    = load(meshparams.mesh_cache);
        mesh = s.mesh;
        fprintf('Loaded: %d nodes, %d elements, %d volumes, %d surface faces\n', ...
            size(mesh.node,1), size(mesh.elem,1), length(mesh.volumes), size(mesh.surf_faces,1));

        % Check gmsh_max_vol: if it changed, delete both caches and fall
        % through to re-mesh so the new size actually takes effect.
        if isfield(mesh, 'gmsh_max_vol')
            if abs(mesh.gmsh_max_vol - meshparams.gmsh_max_vol) / meshparams.gmsh_max_vol > 1e-6
                fprintf(['gmsh_load: gmsh_max_vol changed (%.4g -> %.4g mm^3).\n' ...
                    '  Deleting stale caches and re-meshing...\n'], ...
                    mesh.gmsh_max_vol, meshparams.gmsh_max_vol);
                delete(meshparams.mesh_cache);
                msh_file_stale = strrep(meshparams.mesh_cache, '.mat', '.msh');
                if exist(msh_file_stale, 'file')
                    delete(msh_file_stale);
                end
                % Fall through to re-mesh below
            else
                % Size matches — reconcile symmetry and return.
                if isfield(mesh, 'symmetry')
                    if ~strcmp(mesh.symmetry, meshparams.symmetry)
                        warning(['gmsh_load: cached mesh has symmetry=''%s'' but ' ...
                            'meshparams.symmetry=''%s''. Using cached value.\n' ...
                            'Delete %s to re-mesh with the new setting.'], ...
                            mesh.symmetry, meshparams.symmetry, meshparams.mesh_cache);
                        meshparams.symmetry = mesh.symmetry;
                    end
                else
                    mesh.symmetry = meshparams.symmetry;
                    fprintf('Legacy cache: stamping symmetry=''%s''.\n', meshparams.symmetry);
                end
                return;
            end
        else
            % Legacy cache — stamp both params and return.
            mesh.gmsh_max_vol = meshparams.gmsh_max_vol;
            if isfield(mesh, 'symmetry')
                if ~strcmp(mesh.symmetry, meshparams.symmetry)
                    warning(['gmsh_load: cached mesh has symmetry=''%s'' but ' ...
                        'meshparams.symmetry=''%s''. Using cached value.\n' ...
                        'Delete %s to re-mesh with the new setting.'], ...
                        mesh.symmetry, meshparams.symmetry, meshparams.mesh_cache);
                    meshparams.symmetry = mesh.symmetry;
                end
            else
                mesh.symmetry = meshparams.symmetry;
                fprintf('Legacy cache: stamping symmetry=''%s'' and gmsh_max_vol=%.4g.\n', ...
                    meshparams.symmetry, meshparams.gmsh_max_vol);
            end
            return;
        end
    end

    info      = dir(meshparams.step_path);
    step_path = fullfile(info.folder, info.name);
    step_path = strrep(step_path, '\', '/');
    geo_file  = strrep(meshparams.mesh_cache, '.mat', '.geo');
    msh_file  = strrep(meshparams.mesh_cache, '.mat', '.msh');

    %% --- Level 2 cache: raw .msh exists, skip Gmsh ---
    skip_gmsh = exist(msh_file, 'file');
    if skip_gmsh
        fprintf('Found cached .msh — skipping Gmsh.\n');
    end

    %% --- Write .geo and run Gmsh ---
    if ~skip_gmsh
        % Ensure the cache directory exists before trying to write into it
        geo_dir = fileparts(geo_file);
        if ~isempty(geo_dir) && ~exist(geo_dir, 'dir')
            mkdir(geo_dir);
            fprintf('Created cache directory: %s\n', geo_dir);
        end

        fprintf('Writing .geo to %s\n', geo_file);
        fid = fopen(geo_file, 'w');
        if fid == -1
            error('gmsh_load: cannot open .geo file for writing: %s\nCheck the cache path in Settings.', geo_file);
        end
        fprintf(fid, '// Auto-generated by gmsh_load.m\n\n');
        fprintf(fid, 'SetFactory("OpenCASCADE");\n\n');
        fprintf(fid, 'Merge "%s";\n\n', step_path);

        fprintf(fid, '// Physical volumes\n');
        for v = 1:MAX_VOL
            fprintf(fid, 'Physical Volume("Vol_%d") = {%d};\n', v, v);
        end
        fprintf(fid, '\n');

        % No BooleanFragments — geometry is already cut in CAD
        fprintf(fid, 'BooleanFragments{ Volume{:}; Delete; }{}\n\n');

        fprintf(fid, '// Mesh settings\n');
        gmsh_max_size = (meshparams.gmsh_max_vol * 6 * sqrt(2))^(1/3);
        fprintf(fid, 'Mesh.CharacteristicLengthMax = %.4f;\n', gmsh_max_size);
        fprintf(fid, 'Mesh.CharacteristicLengthMin = %.4f;\n', gmsh_max_size / 10);
        fprintf(fid, 'Mesh.Algorithm3D = 10;\n');   % HXT parallel Delaunay
        fprintf(fid, 'Mesh.Optimize = 1;\n');
        fprintf(fid, 'Mesh.OptimizeNetgen = 0;\n');
        fprintf(fid, 'Coherence;\n');
        fclose(fid);
        fprintf('Geo file written.\n'); drawnow;

        n_threads = feature('numcores');
        cmd = sprintf('"%s" "%s" -3 -format msh2 -o "%s" -nt %d -v 2 2>&1', ...
            meshparams.gmsh_exe, geo_file, msh_file, n_threads);
        fprintf('Running Gmsh (%d threads)...\nCommand: %s\n\n', n_threads, cmd); drawnow;
        [status, result] = system(cmd);
        fprintf('--- Gmsh Output ---\n%s\n-------------------\n', result);
        if status ~= 0 || ~exist(msh_file, 'file')
            error('Gmsh failed — see output above.');
        end
    end

    %% --- Parse ---
    fprintf('Parsing .msh...\n');
    [node, elem, elem_vol] = parse_msh(msh_file, MAX_VOL);

    %% --- Filter phantom volumes ---
    unique_ids  = unique(elem_vol)';
    counts      = arrayfun(@(v) sum(elem_vol == v), unique_ids);
    min_elems   = max(10, 0.03 * length(elem_vol));
    phantom_ids = unique_ids(counts < min_elems);

    if ~isempty(phantom_ids)
        fprintf('\nFiltering %d phantom volume(s) (<%d tets): ', ...
            length(phantom_ids), round(min_elems));
        fprintf('%d ', phantom_ids); fprintf('\n');
        for p = phantom_ids
            fprintf('  Vol %d: %d tets — discarded\n', p, sum(elem_vol == p));
        end
        keep     = ~ismember(elem_vol, phantom_ids);
        elem     = elem(keep, :);
        elem_vol = elem_vol(keep);
    end

    %% --- Remove orphan nodes ---
    usedNodes = unique(elem(:));
    fprintf('Orphan nodes detected: %d\n', size(node,1) - numel(usedNodes));

    newIndex            = zeros(size(node,1), 1);
    newIndex(usedNodes) = 1:numel(usedNodes);
    node                = node(usedNodes, :);
    elem                = newIndex(elem);
    if any(elem(:) == 0)
        error('Re-indexing failed: some elements reference removed nodes.');
    end

    fprintf('Mesh cleaned: %d nodes, %d elements\n', size(node,1), size(elem,1));

    %% --- Merge coincident nodes (tolerance-based) ---
    % Gmsh can produce duplicate nodes at material interfaces — two nodes
    % at the same coordinate with different IDs.  Without merging them the
    % interface faces each have count-of-1 and are misidentified as exterior
    % surfaces.  We merge nodes whose distance is within merge_tol mm.
    %
    % Strategy: build a scaled integer key for each node by snapping
    % coordinates to a grid of spacing merge_tol.  Nodes that snap to the
    % same grid cell are candidates; among candidates keep the one with the
    % lowest index and remap all references.  This is O(N log N) via sort.
    % Merge tolerance: Gmsh interface nodes are nominally coincident but
    % floating-point rounding across BooleanFragments means they can differ
    % by up to ~1e-4 mm.  We use a two-pass strategy:
    %   Pass 1 — exact merge (tol=0): catches perfectly coincident nodes
    %            from a well-behaved conformal mesh.
    %   Pass 2 — tolerance merge (tol=merge_tol): snaps near-coincident
    %            nodes to a coarse grid and merges survivors.
    % Diagnostics are printed so merge_tol can be tuned if interfaces
    % still bleed through (raise it) or valid nodes are over-merged
    % (lower it — should stay well below the smallest element edge length).
    merge_tol = 4e-5;   % mm — must be well below the smallest element edge length.
                        % At gmsh_max_vol=0.1 mm3, edge lengths are ~0.6 mm, so 1e-3 is safe.
                        % Raise toward 1e-2 only if interface faces still appear after meshing.
                        % Lower toward 1e-4 if degenerate elements are reported by assemble.

    % -- Pass 1: exact (zero-tolerance) merge via unique rows --
    [node_uniq, first_occ, remap] = unique(node, 'rows', 'stable');
    nExact = size(node,1) - size(node_uniq,1);
    if nExact > 0
        fprintf('Node merge pass 1 (exact): %d duplicate nodes removed.\n', nExact);
        node = node_uniq;
        elem = remap(elem);
    end

    % -- Pass 2: tolerance merge via grid snapping --
    nBefore  = size(node, 1);
    scale    = 1 / merge_tol;
    keys     = round(node * scale);     % snap to grid

    % Diagnose the spread of near-duplicate candidates before merging
    % so the user can see if the tolerance is appropriate.
    keys_sorted = sortrows(keys);
    diffs = max(abs(diff(keys_sorted, 1, 1)), [], 2);  % max coord diff between consecutive rows
    near  = sum(diffs == 0);   % rows that are identical after snapping
    fprintf('Node merge pass 2 (tol=%.1e mm): %d near-coincident pairs found.\n', ...
        merge_tol, near);

    % Pack 3-column key to scalar using prime-spaced multipliers to avoid
    % collisions across the coordinate ranges present in typical geometries.
    % Using int64 throughout to prevent overflow on large meshes.
    key_strs = int64(keys(:,1)) * int64(1e12) + ...
               int64(keys(:,2)) * int64(1e6)  + ...
               int64(keys(:,3));

    [~, first_occ2, remap2] = unique(key_strs, 'stable');

    nAfter  = numel(first_occ2);
    nMerged = nBefore - nAfter;

    if nMerged > 0
        fprintf('Node merge pass 2: %d nodes -> %d  (%d merged, tol=%.1e mm)\n', ...
            nBefore, nAfter, nMerged, merge_tol);
        node = node(first_occ2, :);
        elem = remap2(elem);
    else
        fprintf('Node merge pass 2: no near-coincident nodes found (tol=%.1e mm).\n', merge_tol);
        fprintf('  If interface faces still appear, raise merge_tol in gmsh_load.m.\n');
    end

    fprintf('Mesh cleaned: %d nodes, %d elements\n', size(node,1), size(elem,1));

    %% --- Post-merge degenerate element check ---
    % Node merging can collapse distinct nodes onto the same point, producing
    % zero-volume tets (two or more identical node indices in one element).
    % Detect these here so the user gets a clear message at mesh time rather
    % than a silent NaN in the assembler.
    node_m_tmp = node / 1000;
    v1t = node_m_tmp(elem(:,1),:); v2t = node_m_tmp(elem(:,2),:);
    v3t = node_m_tmp(elem(:,3),:); v4t = node_m_tmp(elem(:,4),:);
    vols_tmp = abs(dot(v2t-v1t, cross(v3t-v1t, v4t-v1t, 2), 2)) / 6;
    nDegen_merge = sum(vols_tmp < 1e-30);
    if nDegen_merge > 0
        warning(['gmsh_load: node merge produced %d degenerate (zero-volume) elements.\n' ...
            '  This means merge_tol (%.1e mm) is too large — it is collapsing\n' ...
            '  legitimate nodes that are closer together than the merge tolerance.\n' ...
            '  Lower merge_tol in gmsh_load.m (e.g. to %.1e mm) and delete\n' ...
            '  the mesh cache to re-run.'], ...
            nDegen_merge, merge_tol, merge_tol / 5);
    else
        fprintf('Post-merge check: no degenerate elements (merge_tol=%.1e mm is safe).\n', merge_tol);
    end
    unique_ids = unique(elem_vol)';
    nVol       = length(unique_ids);
    fprintf('\nDiscovered %d volumes: ', nVol);
    fprintf('%d ', unique_ids); fprintf('\n');

    volumes = struct();
    for i = 1:nVol
        v = unique_ids(i);
        volumes(i).id               = v;
        volumes(i).n_elem           = sum(elem_vol == v);
        volumes(i).material         = [];
        volumes(i).T_init           = [];
        volumes(i).const_temp       = [];
        volumes(i).coolant          = [];
        volumes(i).coolant_material = [];
        volumes(i).T_coolant        = [];
        volumes(i).V_c              = [];
        volumes(i).D_c              = [];
        volumes(i).R_c              = [];
        volumes(i).x_c              = [];
        volumes(i).h_coolant        = [];
        fprintf('  Vol %d: %d elements\n', v, volumes(i).n_elem);
    end

    %% --- Boundary faces ---
    fprintf('Extracting boundary faces...\n');

    % Every tet contributes 4 faces; record which tet each row came from.
    all_faces    = [elem(:,[1,2,3]); elem(:,[1,2,4]); elem(:,[1,3,4]); elem(:,[2,3,4])];
    tet_of_face  = repmat((1:size(elem,1))', 4, 1);   % tet index per row

    all_faces_sorted = sort(all_faces, 2);
    [~, ia, ic]      = unique(all_faces_sorted, 'rows', 'stable');
    face_counts      = accumarray(ic, 1);

    % ── Filter 1: count-of-1  (true exterior faces) ─────────────────────
    ext_mask   = face_counts(ic) == 1;          % one entry per all_faces row
    ext_ia     = ia(face_counts == 1);           % first-occurrence rows for ext faces
    surf_faces = all_faces(ext_ia, :);
    fprintf('  After exterior filter:   %d faces\n', size(surf_faces, 1));

    % ── Filter 2: material interface faces ──────────────────────────────
    % A face that appears exactly twice but whose two owner tets belong to
    % different elem_vol values is an internal material-interface face.
    % Such faces can leak into surf_faces when node re-indexing produces
    % two geometrically identical but previously-distinct face entries.
    % We identify them from the count-of-2 pool and build a sorted-face
    % blacklist, then remove any surf_face that matches.
    int_ia      = ia(face_counts == 2);          % first occurrence of each shared face
    int_ic_vals = find(face_counts == 2);         % unique-face indices with count 2
    % For each shared unique face, collect the two tet owners
    % (ic maps every all_faces row to its unique-face index)
    [~, loc] = ismember(ic, int_ic_vals);        % loc>0 for shared faces
    shared_rows = find(loc > 0);                 % rows in all_faces that are shared
    shared_uid  = ic(shared_rows);               % unique-face index for each

    % Group by unique-face index to find pairs
    [sorted_uid, sort_ord] = sort(shared_uid);
    sorted_rows            = shared_rows(sort_ord);
    pair_starts            = find([true; diff(sorted_uid) ~= 0]);
    nShared                = length(pair_starts);

    interface_sorted = false(size(all_faces_sorted, 1), 1);  % flag rows in all_faces
    for p = 1:nShared
        r1 = sorted_rows(pair_starts(p));
        r2 = sorted_rows(pair_starts(p) + 1);
        t1 = tet_of_face(r1);
        t2 = tet_of_face(r2);
        if elem_vol(t1) ~= elem_vol(t2)
            % Mark the canonical sorted face row
            interface_sorted(ia(ic(r1))) = true;
        end
    end

    % Remove any surf_face that matches a blacklisted interface face
    sf_sorted        = sort(surf_faces, 2);
    [~, sf_uid]      = ismember(sf_sorted, all_faces_sorted(ia,:), 'rows');
    interface_sf     = interface_sorted(ia(sf_uid));  % which surf_faces are interfaces
    n_interface      = sum(interface_sf);
    surf_faces       = surf_faces(~interface_sf, :);
    fprintf('  After interface filter:  %d faces removed, %d remain\n', ...
        n_interface, size(surf_faces, 1));

    % ── Filter 3: degenerate / zero-area faces ───────────────────────────
    p1 = node(surf_faces(:,1), :);
    p2 = node(surf_faces(:,2), :);
    p3 = node(surf_faces(:,3), :);
    face_areas   = 0.5 * vecnorm(cross(p2-p1, p3-p1, 2), 2, 2);
    area_thresh  = 1e-4 * median(face_areas);
    degen_mask   = face_areas < area_thresh;
    n_degen      = sum(degen_mask);
    surf_faces   = surf_faces(~degen_mask, :);
    fprintf('  After degenerate filter: %d faces removed (thresh=%.3e mm2), %d remain\n', ...
        n_degen, area_thresh, size(surf_faces, 1));

    fprintf('Boundary faces: %d\n', size(surf_faces, 1));

    %% --- Face-to-tet ---
    tet_faces_sorted     = sort(all_faces, 2);
    surf_faces_sorted    = sort(surf_faces, 2);
    [~, face_to_tet_row] = ismember(surf_faces_sorted, tet_faces_sorted, 'rows');
    f2t                  = mod(face_to_tet_row - 1, size(elem,1)) + 1;

    %% --- Recenter (symmetry-aware) ---
    % X: always shift so the nozzle inlet is at X=0.
    % Y/Z: depend on symmetry fraction.
    %   full    — centre on the mass centroid (Y and Z span ± symmetrically).
    %   half    — geometry lives in +Y only; Z centred on centroid.
    %             Shift so min(Y)=0 and Z centred.
    %   quarter — geometry lives in +Y,+Z; shift so min(Y)=0, min(Z)=0.
    node(:, 1) = node(:, 1) - min(node(:, 1));   % X always starts at 0

    sym = meshparams.symmetry;
    switch sym
        case 'full'
            % Centre Y and Z on the geometric centroid so the engine axis
            % (X axis) passes through the middle of the cross-section.
            node(:, 2) = node(:, 2) - (min(node(:,2)) + max(node(:,2))) / 2;
            node(:, 3) = node(:, 3) - (min(node(:,3)) + max(node(:,3))) / 2;
        case 'half'
            % +Y half-space: push min(Y) to 0, centre Z.
            node(:, 2) = node(:, 2) - min(node(:, 2));
            node(:, 3) = node(:, 3) - (min(node(:,3)) + max(node(:,3))) / 2;
        case 'quarter'
            % +Y,+Z quadrant: push min(Y) and min(Z) to 0.
            node(:, 2) = node(:, 2) - min(node(:, 2));
            node(:, 3) = node(:, 3) - min(node(:, 3));
        otherwise
            error('gmsh_load: unknown symmetry ''%s''. Use full / half / quarter.', sym);
    end
    fprintf('Recentered for %s symmetry.\n', sym);

    %% --- Outward normals ---
    fprintf('Computing outward normals...\n');
    p1 = node(surf_faces(:,1), :);
    p2 = node(surf_faces(:,2), :);
    p3 = node(surf_faces(:,3), :);

    face_normals   = cross(p2-p1, p3-p1, 2);
    face_centroids = (p1 + p2 + p3) / 3;

    tet_cents = (node(elem(f2t,1),:) + node(elem(f2t,2),:) + ...
                 node(elem(f2t,3),:) + node(elem(f2t,4),:)) / 4;
    outward   = face_centroids - tet_cents;
    flip_mask = dot(face_normals, outward, 2) < 0;
    face_normals(flip_mask,:) = -face_normals(flip_mask,:);
    face_normals = face_normals ./ vecnorm(face_normals, 2, 2);
    fprintf('Normals complete.\n'); drawnow;

    %% --- Discovery plot ---
    colors   = distinguishable_colors(nVol);
    face_vol = elem_vol(f2t);
    edge_col = [0.15 0.15 0.15];

    figure('Name', 'Discovered Volumes', 'Color', 'k'); hold on;
    leg_entries = cell(nVol, 1);
    for i = 1:nVol
        v    = unique_ids(i);
        mask = face_vol == v;
        trisurf(surf_faces(mask,:), node(:,1), node(:,2), node(:,3), ...
            'FaceColor', colors(i,:), 'FaceAlpha', 1.0, 'EdgeColor', edge_col);
        leg_entries{i} = sprintf('Vol %d  (%d tets)', v, volumes(i).n_elem);
    end
    axis equal; view([0 0]);
    xlabel('X (mm)', 'Color', 'w'); ylabel('Y (mm)', 'Color', 'w'); zlabel('Z (mm)', 'Color', 'w');
    title('Discovered Volumes', 'Color', 'w');
    leg = legend(leg_entries, 'Location', 'best');
    leg.Color = 'k'; leg.TextColor = 'w'; leg.EdgeColor = 'w';
    ax = gca; ax.Color = 'k'; ax.XColor = 'w'; ax.YColor = 'w'; ax.ZColor = 'w';
    set(gcf, 'Color', 'k');
    drawnow;
    fprintf("================= Confirm Volumes ===============\n");
    pause;

    %% --- Pack and cache ---
    mesh.node           = node;
    mesh.node_m         = node / 1000;
    mesh.elem           = elem;
    mesh.elem_vol       = elem_vol;
    mesh.elem_mat       = zeros(size(elem_vol), 'int32');
    mesh.surf_faces     = surf_faces;
    mesh.face_normals   = face_normals;
    mesh.face_centroids = face_centroids;
    mesh.f2t            = f2t;
    mesh.volumes        = volumes;
    mesh.inner_mask     = [];
    mesh.outer_mask     = [];
    mesh.angles         = [];
    mesh.symmetry       = meshparams.symmetry;
    mesh.gmsh_max_vol   = meshparams.gmsh_max_vol;

    save(meshparams.mesh_cache, 'mesh', '-v7.3');
    fprintf('Mesh cached to %s\n', meshparams.mesh_cache);
end


% =========================================================================
%  PARSE  (optimized)
% =========================================================================
function [node, elem, elem_vol] = parse_msh(msh_file, max_vol)
    fid        = fopen(msh_file, 'r');
    node       = [];
    elem       = [];
    elem_vol   = [];
    id_to_idx  = [];
    tag_to_vol = containers.Map('KeyType', 'int32', 'ValueType', 'int32');

    while ~feof(fid)
        line = strtrim(fgetl(fid));

        % --- $PhysicalNames ---
        if strcmp(line, '$PhysicalNames')
            n_names = fscanf(fid, '%d', 1); fgetl(fid);
            for i = 1:n_names
                parts = regexp(strtrim(fgetl(fid)), ...
                    '^(\d+)\s+(\d+)\s+"(.+)"$', 'tokens');
                if isempty(parts); continue; end
                if str2double(parts{1}{1}) ~= 3; continue; end
                tag     = int32(str2double(parts{1}{2}));
                tok     = regexp(parts{1}{3}, '^Vol_(\d+)', 'tokens');
                if isempty(tok); continue; end
                vol_idx = str2double(tok{1}{1});
                if vol_idx < 1 || vol_idx > max_vol; continue; end
                tag_to_vol(tag) = vol_idx;
                fprintf('  tag %d -> Vol %d\n', tag, vol_idx);
            end
        end

        % --- $Nodes ---
        if strcmp(line, '$Nodes')
            n        = fscanf(fid, '%d', 1); fgetl(fid);
            data     = fscanf(fid, '%d %f %f %f', [4, n]);
            gmsh_ids = data(1, :);
            node     = data(2:4, :)';

            % OPT: vectorized scatter-index
            max_id    = max(gmsh_ids);
            id_to_idx = zeros(max_id, 1, 'int32');
            id_to_idx(gmsh_ids) = int32(1:n);

            fgetl(fid);
        end

        % --- $Elements ---
        if strcmp(line, '$Elements')
            n = fscanf(fid, '%d', 1); fgetl(fid);

            % OPT: pre-allocate worst-case, trim at end
            elem_buf = zeros(n, 4, 'int32');
            evol_buf = zeros(n, 1, 'int32');
            eIdx     = 0;
            skipped  = 0;

            for i = 1:n
                % OPT: sscanf instead of str2num
                row = sscanf(fgetl(fid), '%d')';

                if length(row) < 4 || row(2) ~= 4; skipped = skipped + 1; continue; end

                n_tags     = row(3);
                phys_tag   = int32(row(4));
                node_start = 3 + n_tags + 1;

                if length(row) < node_start + 3; skipped = skipped + 1; continue; end

                gmsh_nodes = row(node_start : node_start + 3);

                if ~isKey(tag_to_vol, phys_tag); skipped = skipped + 1; continue; end

                local_nodes = id_to_idx(gmsh_nodes);
                if any(local_nodes == 0); skipped = skipped + 1; continue; end

                eIdx = eIdx + 1;
                elem_buf(eIdx, :) = local_nodes';
                evol_buf(eIdx)    = tag_to_vol(phys_tag);
            end

            elem     = elem_buf(1:eIdx, :);
            elem_vol = evol_buf(1:eIdx);
            fprintf('Parsed: %d tets, %d skipped\n', eIdx, skipped);
        end
    end
    fclose(fid);
end


% =========================================================================
%  UTILITIES
% =========================================================================
function colors = distinguishable_colors(n)
    base = [0.85 0.20 0.20;
            0.90 0.50 0.15;
            0.85 0.80 0.10;
            0.30 0.70 0.25;
            0.10 0.55 0.80;
            0.15 0.25 0.75;
            0.55 0.20 0.80;
            0.85 0.30 0.65;
            0.15 0.70 0.65;
            0.60 0.35 0.20;
            0.50 0.50 0.50;
            0.95 0.65 0.75];
    colors = base(mod((0:n-1)', size(base,1)) + 1, :);
end
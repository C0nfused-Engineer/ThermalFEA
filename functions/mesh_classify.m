function mesh = mesh_classify(mesh, meshparams)
% MESH_CLASSIFY  Detect contiguous surface regions by flood-fill, then let
%   the user label each one interactively by clicking on the mesh.
%
%   Algorithm
%   ---------
%   Builds an edge-adjacency graph over surf_faces.  Starting from any
%   unlabelled face a BFS flood expands to neighbours whose face normal
%   differs from the seed normal by less than meshparams.region_thresh
%   degrees.  Sharp creases stop the flood, naturally isolating flat,
%   cylindrical, and conical patches from one another.
%
%   Interaction
%   -----------
%   A figure shows all detected regions in distinct colours.  Buttons on
%   the right let the user assign 'bartz', 'insulated', or 'coolant' to any
%   region.  Click a region on the mesh to select it (yellow highlight),
%   then click a condition button.  Click Done when finished.
%   Unassigned regions default to 'insulated'.
%
%   Parameters
%   ----------
%   meshparams.region_thresh  - dihedral stop angle in degrees (default 25).
%                               Smaller = more regions / finer detail.
%
%   Fields added to mesh
%   --------------------
%   mesh.regions(i)
%       .id        - region index
%       .face_idx  - indices into mesh.surf_faces
%       .node_idx  - unique node indices
%       .label     - 'bartz' | 'insulated' | 'coolant' | 'ambient' | 'arc'
%       .color     - 1x3 RGB used in plots
%   mesh.region_id   - nSurfFaces x 1  region index per surface face
%   mesh.inner_mask  - logical  true for 'bartz' faces
%   mesh.outer_mask  - logical  true for faces with no active BC
%   mesh.ambient_mask- logical  true for 'ambient' faces
%   mesh.arc_mask    - logical  true for 'arc' faces
%   mesh.angles      - [] (retired; was the old radial-angle heuristic)
%
%   Caching
%   -------
%   Labelled regions are written back to meshparams.mesh_cache.  On the
%   next run the interactive step is skipped automatically.

    %% --- Default threshold ---
    if ~isfield(meshparams, 'region_thresh')
        meshparams.region_thresh = 25;
    end

    reclassify   = isfield(meshparams, 'reclassify') && meshparams.reclassify;
    has_regions  = isfield(mesh, 'regions') && ~isempty(mesh.regions) && ...
                   all(arrayfun(@(r) ~isempty(r.label), mesh.regions));

    %% ---------------------------------------------------------------
    %  Cache hit — regions already labelled
    %% ---------------------------------------------------------------
    if has_regions && ~reclassify
        fprintf('mesh_classify: labelled regions found in cache — skipping interactive setup.\n');
        mesh = rebuild_masks(mesh);
        return;
    end

    %% ---------------------------------------------------------------
    %  Reclassify — regions already detected, re-open UI only
    %% ---------------------------------------------------------------
    if has_regions && reclassify
        fprintf('mesh_classify: reclassify=true — reopening UI with existing regions.\n');

        LABEL_COLORS = struct( ...
            'insulated', [0.35 0.45 0.75], ...
            'bartz',     [0.85 0.20 0.20], ...
            'coolant',   [0.90 0.55 0.10], ...
            'ambient',   [0.20 0.70 0.40], ...
            'arc',       [0.75 0.20 0.90]);

        regions = label_regions_interactively(mesh, mesh.regions, mesh.region_id, LABEL_COLORS);

        mesh.regions = regions;
        mesh = rebuild_masks(mesh);

        fprintf('mesh_classify: saving to %s\n', meshparams.mesh_cache);
        save(meshparams.mesh_cache, 'mesh', '-v7.3');
        fprintf('mesh_classify: cache updated.\n');
        return;
    end

    %% ---------------------------------------------------------------
    %  1.  Build face-edge adjacency
    %% ---------------------------------------------------------------
    fprintf('mesh_classify: building face adjacency...\n');

    surf_faces = mesh.surf_faces;
    nFaces     = size(surf_faces, 1);

    % Each triangle has 3 edges; key each as sorted [min max] node pair.
    edges = [ surf_faces(:,[1,2]); surf_faces(:,[2,3]); surf_faces(:,[1,3]) ];
    edges = sort(edges, 2);
    face_of_edge = [(1:nFaces)'; (1:nFaces)'; (1:nFaces)'];

    [~, ~, ic] = unique(edges, 'rows', 'stable');

    % adj{f} = row-vector of face indices sharing an edge with f
    adj = cell(nFaces, 1);
    for e = 1:length(ic)
        ue       = ic(e);
        f        = face_of_edge(e);
        siblings = face_of_edge(ic == ue);
        siblings(siblings == f) = [];
        adj{f}   = [adj{f}, siblings'];
    end

    fprintf('  %d surface faces processed.\n', nFaces);

    %% ---------------------------------------------------------------
    %  2.  BFS flood-fill region detection
    %% ---------------------------------------------------------------
    fprintf('mesh_classify: flood-filling regions (thresh=%.0f deg)...\n', ...
        meshparams.region_thresh);

    normals   = mesh.face_normals;   % nFaces x 3 unit normals
    cos_thresh = cosd(meshparams.region_thresh);

    region_id = zeros(nFaces, 1, 'int32');
    nRegions  = 0;
    queue     = zeros(nFaces, 1, 'int32');

    for seed = 1:nFaces
        if region_id(seed) ~= 0; continue; end

        nRegions = nRegions + 1;
        rid      = int32(nRegions);

        q_head = 1; q_tail = 1;
        queue(q_tail)   = int32(seed);
        region_id(seed) = rid;

        while q_head <= q_tail
            f      = queue(q_head);
            q_head = q_head + 1;

            for nb = adj{f}
                if region_id(nb) ~= 0; continue; end
                if dot(normals(f,:), normals(nb,:)) >= cos_thresh
                    region_id(nb)        = rid;
                    q_tail               = q_tail + 1;
                    queue(q_tail)        = int32(nb);
                end
            end
        end
    end

    fprintf('  Detected %d regions.\n', nRegions);

    %% ---------------------------------------------------------------
    %  3.  Build region structs (all default to 'insulated')
    %% ---------------------------------------------------------------
    LABEL_COLORS = struct( ...
        'insulated', [0.35 0.45 0.75], ...
        'bartz',     [0.85 0.20 0.20], ...
        'coolant',   [0.90 0.55 0.10], ...
        'ambient',   [0.20 0.70 0.40], ...
        'arc',       [0.75 0.20 0.90]);

    regions = struct('id',{}, 'face_idx',{}, 'node_idx',{}, 'label',{}, 'color',{});

    for r = 1:nRegions
        fidx            = find(region_id == r);
        nidx            = unique(surf_faces(fidx, :));
        regions(r).id       = r;
        regions(r).face_idx = fidx;
        regions(r).node_idx = nidx;
        regions(r).label    = 'insulated';
        regions(r).color    = LABEL_COLORS.insulated;
        fprintf('  Region %2d: %5d faces\n', r, numel(fidx));
    end

    %% ---------------------------------------------------------------
    %  4.  Interactive click-to-label figure
    %% ---------------------------------------------------------------
    regions = label_regions_interactively(mesh, regions, region_id, LABEL_COLORS);

    %% ---------------------------------------------------------------
    %  5.  Store and rebuild masks
    %% ---------------------------------------------------------------
    mesh.regions   = regions;
    mesh.region_id = region_id;
    mesh.angles    = [];

    mesh = rebuild_masks(mesh);

    %% --- Write back to mesh cache ---
    fprintf('mesh_classify: saving to %s\n', meshparams.mesh_cache);
    save(meshparams.mesh_cache, 'mesh', '-v7.3');
    fprintf('mesh_classify: cache updated.\n');
end


% =========================================================================
%  INTERACTIVE LABELLING
% =========================================================================
function regions = label_regions_interactively(mesh, regions, region_id, LABEL_COLORS)

    LABEL_NAMES = {'bartz', 'insulated', 'coolant', 'ambient', 'arc'};
    LABEL_BTN_COLORS = { ...
        LABEL_COLORS.bartz, ...
        LABEL_COLORS.insulated, ...
        LABEL_COLORS.coolant, ...
        LABEL_COLORS.ambient, ...
        LABEL_COLORS.arc};

    node       = mesh.node;
    surf_faces = mesh.surf_faces;
    nRegions   = length(regions);

    %% --- Figure + axes ---
    fig = figure('Name', 'Surface Region Labelling', 'Color', 'k', ...
        'Position', [60 60 1400 860], ...
        'MenuBar', 'none', 'ToolBar', 'figure');

    ax = axes('Parent', fig, 'Position', [0.01 0.04 0.77 0.90]);
    hold(ax, 'on');
    axis(ax, 'equal');
    view(ax, [0 0]);
    xlabel(ax, 'X (mm)', 'Color', 'w');
    ylabel(ax, 'Y (mm)', 'Color', 'w');
    zlabel(ax, 'Z (mm)', 'Color', 'w');
    title(ax, 'Click a region  →  assign condition  →  DONE', ...
        'Color', 'w', 'FontSize', 12);
    style_dark(ax, fig);

    %% --- Right-hand control panel ---
    panel = uipanel('Parent', fig, ...
        'Position',        [0.80 0.04 0.19 0.90], ...
        'BackgroundColor', [0.10 0.10 0.10], ...
        'ForegroundColor', 'w', ...
        'Title',           'Condition', ...
        'FontSize',        11, 'FontWeight', 'bold');

    % Shared mutable state (accessed by closures below)
    selected_region = 0;

    % Status bar along the bottom of the figure
    status_lbl = uicontrol('Parent', fig, ...
        'Style',               'text', ...
        'Units',               'normalized', ...
        'Position',            [0.01 0.005 0.77 0.025], ...
        'String',              'Click any region to select it.', ...
        'HorizontalAlignment', 'left', ...
        'BackgroundColor',     'k', ...
        'ForegroundColor',     [0.70 0.70 0.70], ...
        'FontSize',            9);

    % --- Condition buttons (top of panel) ---
    % 5 buttons: fit them in the top ~55% of the panel with tighter spacing.
    btn_h   = 0.075;
    btn_gap = 0.008;
    top_y   = 0.90;
    btn_handles = gobjects(length(LABEL_NAMES), 1);   %#ok<PREALL>

    for b = 1:length(LABEL_NAMES)
        lbl = LABEL_NAMES{b};
        bg  = LABEL_BTN_COLORS{b};
        btn_handles(b) = uicontrol('Parent', panel, ...
            'Style',           'pushbutton', ...
            'Units',           'normalized', ...
            'Position',        [0.05, top_y - (b-1)*(btn_h+btn_gap), 0.90, btn_h], ...
            'String',          upper(lbl), ...
            'BackgroundColor', bg, ...
            'ForegroundColor', [1 1 1], ...
            'FontSize',        11, 'FontWeight', 'bold', ...
            'Callback',        @(~,~) assign_label(lbl));
    end

    % Bottom of the last button: top_y - 4*(btn_h+btn_gap) = ~0.548
    btn_block_bottom = top_y - (length(LABEL_NAMES)-1)*(btn_h+btn_gap) - 0.01;

    % --- Summary text (sits just below the buttons) ---
    summary_h = 0.05;
    summary_y = btn_block_bottom - summary_h - 0.01;
    uicontrol('Parent', panel, ...
        'Style',               'text', ...
        'Units',               'normalized', ...
        'Position',            [0.02 summary_y 0.96 summary_h], ...
        'String',              sprintf('%d regions  (default: insulated)', nRegions), ...
        'HorizontalAlignment', 'center', ...
        'BackgroundColor',     [0.10 0.10 0.10], ...
        'ForegroundColor',     [0.60 0.60 0.60], ...
        'FontSize',            9);

    % --- Scrollable region list (fills space between summary and Done button) ---
    list_top = summary_y - 0.01;
    list_bot = 0.13;   % leave room for Done button at the bottom
    list_box = uicontrol('Parent', panel, ...
        'Style',               'listbox', ...
        'Units',               'normalized', ...
        'Position',            [0.02 list_bot 0.96 max(0.05, list_top - list_bot)], ...
        'String',              make_list_strings(regions), ...
        'BackgroundColor',     [0.10 0.10 0.10], ...
        'ForegroundColor',     [0.85 0.85 0.85], ...
        'FontSize',            8, ...
        'FontName',            'Courier', ...
        'Callback',            @(src,~) listbox_select(src));

    % --- Done button ---
    uicontrol('Parent', panel, ...
        'Style',           'pushbutton', ...
        'Units',           'normalized', ...
        'Position',        [0.05, 0.02, 0.90, 0.08], ...
        'String',          'DONE', ...
        'BackgroundColor', [0.20 0.55 0.20], ...
        'ForegroundColor', [1 1 1], ...
        'FontSize',        13, 'FontWeight', 'bold', ...
        'Callback',        @(~,~) close(fig));

    %% --- Draw one patch per region ---
    patch_handles = gobjects(nRegions, 1);

    for r = 1:nRegions
        fidx = regions(r).face_idx;
        fv   = surf_faces(fidx, :);

        ph = trisurf(fv, node(:,1), node(:,2), node(:,3), ...
            'FaceColor', regions(r).color, ...
            'EdgeColor', 'none', 'FaceAlpha', 1.0, ...
            'Parent', ax);

        ph.ButtonDownFcn  = @(~,~) select_region(r);
        patch_handles(r)  = ph;
    end

    % Highlight overlay — initially hidden, reused on every selection
    hl_faces = surf_faces(regions(1).face_idx, :);
    highlight_ph = trisurf(hl_faces, node(:,1), node(:,2), node(:,3), ...
        'FaceColor', 'none', ...
        'EdgeColor', [1.0 1.0 0.0], 'EdgeAlpha', 1.0, 'LineWidth', 1.8, ...
        'Parent', ax, 'Visible', 'off', 'HitTest', 'off');

    %% --- Block until figure is closed ---
    fprintf('\n  [mesh_classify]  Click a region  ->  click condition button  ->  DONE\n\n');
    waitfor(fig);

    % ----------------------------------------------------------------
    %  NESTED CALLBACKS  (closures over fig, ax, regions, etc.)
    % ----------------------------------------------------------------

    function select_region(r)
        selected_region = r;
        update_highlight(r);
        set(list_box, 'Value', r);
        set(status_lbl, 'String', ...
            sprintf('Selected: Region %d  (%d faces)  —  %s', ...
                r, numel(regions(r).face_idx), regions(r).label));
        drawnow;
    end

    function listbox_select(src)
        r = src.Value;
        select_region(r);
    end

    function assign_label(lbl)
        if selected_region == 0
            set(status_lbl, 'String', '  ⚠  Select a region first!');
            return;
        end
        r                    = selected_region;
        regions(r).label     = lbl;
        regions(r).color     = LABEL_COLORS.(lbl);

        % Recolour the region patch
        set(patch_handles(r), 'FaceColor', LABEL_COLORS.(lbl));

        % Refresh the highlight so it stays on top after colour change
        update_highlight(r);

        % Update list and status
        set(list_box,   'String', make_list_strings(regions));
        set(list_box,   'Value',  r);
        set(status_lbl, 'String', ...
            sprintf('Region %d  (%d faces)  →  %s', ...
                r, numel(regions(r).face_idx), lbl));

        fprintf('  Region %d  ->  %s\n', r, lbl);
        drawnow;
    end

    function update_highlight(r)
        fv = surf_faces(regions(r).face_idx, :);
        set(highlight_ph, ...
            'Faces',    fv, ...
            'Vertices', node, ...
            'Visible',  'on');
        uistack(highlight_ph, 'top');
    end
end


% =========================================================================
%  HELPERS
% =========================================================================
function mesh = rebuild_masks(mesh)
    nFaces            = size(mesh.surf_faces, 1);
    mesh.inner_mask   = false(nFaces, 1);
    mesh.outer_mask   = true(nFaces,  1);   % default everything to outer
    mesh.ambient_mask = false(nFaces, 1);
    mesh.arc_mask     = false(nFaces, 1);
    mesh.coolant_mask = false(nFaces, 1);   % was missing — caused coolant BC to never activate

    for r = 1:length(mesh.regions)
        lbl  = mesh.regions(r).label;
        fidx = mesh.regions(r).face_idx;
        switch lbl
            case 'bartz'
                mesh.inner_mask(fidx)   = true;
                mesh.outer_mask(fidx)   = false;
            case 'coolant'
                mesh.coolant_mask(fidx) = true;
                mesh.outer_mask(fidx)   = false;
            case 'ambient'
                mesh.ambient_mask(fidx) = true;
                mesh.outer_mask(fidx)   = false;
            case 'arc'
                mesh.arc_mask(fidx)     = true;
                mesh.outer_mask(fidx)   = false;
        end
    end

    labels       = {mesh.regions.label};
    n_bartz      = sum(mesh.inner_mask);
    n_insulated  = sum(strcmp(labels, 'insulated'));
    n_coolant    = sum(mesh.coolant_mask);
    n_ambient    = sum(mesh.ambient_mask);
    n_arc        = sum(mesh.arc_mask);
    fprintf('mesh_classify: masks rebuilt — %d bartz faces | %d insulated regions | %d coolant faces | %d ambient faces | %d arc faces\n', ...
        n_bartz, n_insulated, n_coolant, n_ambient, n_arc);
end


function strs = make_list_strings(regions)
    % Returns a cell array of strings for the listbox, one per region.
    nR   = length(regions);
    strs = cell(nR, 1);
    lbl_short = struct('bartz','BAR', 'insulated','INS', 'coolant','COO', ...
                       'ambient','AMB', 'arc','ARC');
    for r = 1:nR
        lbl = regions(r).label;
        if isfield(lbl_short, lbl)
            tag = lbl_short.(lbl);
        else
            tag = upper(lbl(1:min(3,end)));   % fallback: first 3 chars
        end
        strs{r}  = sprintf('[%s] R%-3d  %d faces', ...
            tag, r, numel(regions(r).face_idx));
    end
end


function style_dark(ax, fig)
    ax.Color          = 'k';
    ax.XColor         = 'w';
    ax.YColor         = 'w';
    ax.ZColor         = 'w';
    ax.GridColor      = [0.3 0.3 0.3];
    grid(ax, 'on');
    ax.GridAlpha      = 0.6;
    ax.Title.Color    = 'w';
    ax.XLabel.Color   = 'w';
    ax.YLabel.Color   = 'w';
    ax.ZLabel.Color   = 'w';
    if nargin >= 2
        fig.Color = 'k';
    end
end
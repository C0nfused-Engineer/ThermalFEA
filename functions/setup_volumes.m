function mesh = setup_volumes(mesh, materials, meshparams)
% SETUP_VOLUMES  Interactive per-volume material and BC configuration.
%
%   A single figure shows the full mesh.  Clicking a volume (or its entry
%   in the volume list) selects it and loads its current settings into the
%   right-hand panel.  Changes are applied immediately to the in-memory
%   struct; clicking Done finalises and writes the cache.
%
%   Panel fields per volume
%   -----------------------
%     Material       — dropdown of solid materials
%     T_init         — edit box (K)
%     Const temp     — checkbox
%     Has coolant    — checkbox  (reveals coolant sub-panel when checked)
%
%   Coolant sub-panel (per channel)
%     Coolant fluid  — dropdown of fluid materials
%     T_coolant      — edit box (K)
%     V_c / D_c / R_c / x_c — edit boxes (m/s, mm, mm, mm)
%     Add Channel    — appends a channel; live preview in 3D view
%     Delete last    — removes the most recently added channel
%
%   Caching
%   -------
%   Same pattern as before: if every volume already has a material set the
%   interactive step is skipped and elem_mat is rebuilt from the cache.

    nVol = length(mesh.volumes);

    reconfig       = isfield(meshparams, 'reconfig_volumes') && meshparams.reconfig_volumes;
    all_configured = all(arrayfun(@(v) ~isempty(v.material), mesh.volumes));

    %% --- Cache hit ---
    if all_configured && ~reconfig
        fprintf('setup_volumes: volume config already present in cache — skipping.\n');
        for i = 1:nVol
            mesh.elem_mat(mesh.elem_vol == mesh.volumes(i).id) = mesh.volumes(i).material;
        end
        return;
    end

    if all_configured && reconfig
        fprintf('setup_volumes: reconfig_volumes=true — reopening UI with existing config.\n');
    end

    %% --- Pre-compute helpers ---
    face_vol   = mesh.elem_vol(mesh.f2t);
    node       = mesh.node;
    vol_colors = distinguishable_colors(nVol);
    edge_col   = [0.15 0.15 0.15];
    gray       = [0.35 0.35 0.35];

    solid_mats = find(arrayfun(@(m) ~m.isFluid, materials));
    fluid_mats = find(arrayfun(@(m)  m.isFluid, materials));
    if isempty(solid_mats)
        error('setup_volumes: no solid (isFluid=false) materials found.');
    end

    solid_names = arrayfun(@(i) materials(i).name, solid_mats, 'UniformOutput', false);
    fluid_names = arrayfun(@(i) materials(i).name, fluid_mats, 'UniformOutput', false);

    % Initialise unconfigured volumes with safe defaults so the panel
    % always has something to display.
    for i = 1:nVol
        if isempty(mesh.volumes(i).material)
            mesh.volumes(i).material         = solid_mats(1);
            mesh.volumes(i).T_init           = 300;
            mesh.volumes(i).const_temp       = false;
            mesh.volumes(i).coolant          = false;
            mesh.volumes(i).coolant_material = fluid_mats(1);
            mesh.volumes(i).T_coolant        = 300;
            mesh.volumes(i).V_c              = [];
            mesh.volumes(i).D_c              = [];
            mesh.volumes(i).R_c              = [];
            mesh.volumes(i).x_c              = [];
            mesh.volumes(i).h_coolant        = [];
        end
    end

    %% ===================================================================
    %  BUILD FIGURE
    %% ===================================================================
    fig = figure('Name', 'Volume Setup', 'Color', 'k', ...
        'Position', [40 40 1500 880], ...
        'MenuBar', 'none', 'ToolBar', 'figure');

    % 3-D axes  (left 75%)
    ax = axes('Parent', fig, 'Position', [0.01 0.04 0.72 0.92]);
    hold(ax, 'on'); axis(ax, 'equal'); view(ax, [0 0]);
    xlabel(ax,'X (mm)','Color','w'); ylabel(ax,'Y (mm)','Color','w');
    zlabel(ax,'Z (mm)','Color','w');
    title(ax,'Click a volume to select it','Color','w','FontSize',11);
    style_dark(ax, fig);

    % Right panel  (right 24%)
    panel = uipanel('Parent', fig, ...
        'Position',        [0.745 0.04 0.248 0.92], ...
        'BackgroundColor', [0.10 0.10 0.10], ...
        'ForegroundColor', 'w', ...
        'Title',           'Volume Properties', ...
        'FontSize',        11, 'FontWeight', 'bold');

    %% --- Volume list (top of panel) ---
    vol_list_strs = arrayfun(@(i) ...
        sprintf('Vol %d  (%d tets)', mesh.volumes(i).id, mesh.volumes(i).n_elem), ...
        1:nVol, 'UniformOutput', false);

    vol_list = uicontrol('Parent', panel, ...
        'Style',           'listbox', ...
        'Units',           'normalized', ...
        'Position',        [0.02 0.78 0.96 0.18], ...
        'String',          vol_list_strs, ...
        'Value',           1, ...
        'BackgroundColor', [0.14 0.14 0.14], ...
        'ForegroundColor', [0.90 0.90 0.90], ...
        'FontSize',        9, 'FontName', 'Courier', ...
        'Callback',        @(src,~) select_volume(src.Value));

    % --- Separator line ---
    % (approximated by a narrow dark panel)
    uipanel('Parent', panel, 'Position', [0 0.765 1 0.005], ...
        'BackgroundColor', [0.30 0.30 0.30], 'BorderType', 'none');

    %% --- Property fields (middle band) ---
    % Left-aligned two-column layout.
    % Labels sit at LX, controls start at CX_mat (wider) or CX_tinit (narrow).
    LX       = 0.03;
    LW_lbl   = 0.28;   % label width
    CX_mat   = 0.33;   % material dropdown start — wide to show long names
    CW_mat   = 0.64;   % material dropdown width
    CX_tinit = 0.33;   % T_init label start
    CW_tinit = 0.28;   % T_init box width — kept small
    bg = [0.14 0.14 0.14];
    fg = [0.92 0.92 0.92];

    % -- Row helper: returns y position for row r (0=top, counting down) --
    row_top  = 0.695;
    row_h    = 0.063;
    row_gap  = 0.004;
    rowy = @(r) row_top - r*(row_h + row_gap);

    % Row 0: Material  (left-aligned label + wide dropdown)
    make_label_left(panel, 'Material', LX, rowy(0), LW_lbl, row_h);
    h_mat = uicontrol('Parent', panel, 'Style', 'popupmenu', ...
        'Units', 'normalized', 'Position', [CX_mat rowy(0) CW_mat row_h], ...
        'String', solid_names, 'Value', 1, ...
        'BackgroundColor', bg, 'ForegroundColor', fg, 'FontSize', 9, ...
        'Callback', @(src,~) field_changed());

    % Row 1: T_init  (left-aligned label + narrow edit box)
    make_label_left(panel, 'T init (K)', LX, rowy(1), LW_lbl, row_h);
    h_tinit = uicontrol('Parent', panel, 'Style', 'edit', ...
        'Units', 'normalized', 'Position', [CX_tinit rowy(1) CW_tinit row_h], ...
        'String', '300', ...
        'BackgroundColor', bg, 'ForegroundColor', fg, 'FontSize', 9, ...
        'Callback', @(src,~) field_changed());

    % Row 2: Const temp checkbox
    h_consttemp = uicontrol('Parent', panel, 'Style', 'checkbox', ...
        'Units', 'normalized', 'Position', [LX rowy(2) 0.94 row_h], ...
        'String', 'Hold at constant temperature', ...
        'Value', 0, ...
        'BackgroundColor', [0.10 0.10 0.10], 'ForegroundColor', fg, 'FontSize', 9, ...
        'Callback', @(src,~) field_changed());

    % Row 3: Has coolant checkbox
    h_coolant_chk = uicontrol('Parent', panel, 'Style', 'checkbox', ...
        'Units', 'normalized', 'Position', [LX rowy(3) 0.94 row_h], ...
        'String', 'Has coolant channels', ...
        'Value', 0, ...
        'BackgroundColor', [0.10 0.10 0.10], 'ForegroundColor', fg, 'FontSize', 9, ...
        'Callback', @(src,~) toggle_coolant_panel(src.Value));

    %% --- Coolant sub-panel (visible only when coolant checkbox is on) ---
    % Occupies y = 0.02..0.40
    cool_panel = uipanel('Parent', panel, ...
        'Position',        [0.01 0.08 0.98 0.40], ...
        'BackgroundColor', [0.12 0.12 0.12], ...
        'ForegroundColor', [0.75 0.75 0.75], ...
        'Title',           'Coolant Channels', ...
        'FontSize',        9, 'Visible', 'off');

    crow_top = 0.88;
    crow_h   = 0.10;
    crow_gap = 0.02;
    crowy = @(r) crow_top - r*(crow_h + crow_gap);
    CLX = 0.03; CLW = 0.44;
    CCX = 0.49; CCW = 0.48;

    % Coolant fluid dropdown
    make_label(cool_panel, 'Fluid', CLX, crowy(0), CLW, crow_h);
    h_cmat = uicontrol('Parent', cool_panel, 'Style', 'popupmenu', ...
        'Units', 'normalized', 'Position', [CCX crowy(0) CCW crow_h], ...
        'String', fluid_names, 'Value', 1, ...
        'BackgroundColor', bg, 'ForegroundColor', fg, 'FontSize', 8);

    % T_coolant
    make_label(cool_panel, 'T cool (K)', CLX, crowy(1), CLW, crow_h);
    h_tcool = uicontrol('Parent', cool_panel, 'Style', 'edit', ...
        'Units', 'normalized', 'Position', [CCX crowy(1) CCW crow_h], ...
        'String', '300', ...
        'BackgroundColor', bg, 'ForegroundColor', fg, 'FontSize', 8);

    % Channel numeric inputs
    make_label(cool_panel, 'V (m/s)',  CLX, crowy(2), CLW, crow_h);
    h_Vc = uicontrol('Parent', cool_panel, 'Style', 'edit', ...
        'Units','normalized','Position',[CCX crowy(2) CCW crow_h], ...
        'String','10','BackgroundColor',bg,'ForegroundColor',fg,'FontSize',8);

    make_label(cool_panel, 'D (mm)',   CLX, crowy(3), CLW, crow_h);
    h_Dc = uicontrol('Parent', cool_panel, 'Style', 'edit', ...
        'Units','normalized','Position',[CCX crowy(3) CCW crow_h], ...
        'String','2','BackgroundColor',bg,'ForegroundColor',fg,'FontSize',8);

    make_label(cool_panel, 'R_c (mm)', CLX, crowy(4), CLW, crow_h);
    h_Rc = uicontrol('Parent', cool_panel, 'Style', 'edit', ...
        'Units','normalized','Position',[CCX crowy(4) CCW crow_h], ...
        'String','10','BackgroundColor',bg,'ForegroundColor',fg,'FontSize',8);

    make_label(cool_panel, 'x_c (mm)', CLX, crowy(5), CLW, crow_h);
    h_xc = uicontrol('Parent', cool_panel, 'Style', 'edit', ...
        'Units','normalized','Position',[CCX crowy(5) CCW crow_h], ...
        'String','0','BackgroundColor',bg,'ForegroundColor',fg,'FontSize',8);

    % Add / Delete buttons side by side
    btn_y = crowy(6);
    uicontrol('Parent', cool_panel, 'Style', 'pushbutton', ...
        'Units','normalized','Position',[CLX btn_y 0.45 crow_h], ...
        'String','+ Add Channel', ...
        'BackgroundColor',[0.15 0.45 0.15],'ForegroundColor','w', ...
        'FontSize',8,'FontWeight','bold', ...
        'Callback', @(~,~) add_channel());

    uicontrol('Parent', cool_panel, 'Style', 'pushbutton', ...
        'Units','normalized','Position',[0.52 btn_y 0.45 crow_h], ...
        'String','- Delete Last', ...
        'BackgroundColor',[0.45 0.15 0.15],'ForegroundColor','w', ...
        'FontSize',8,'FontWeight','bold', ...
        'Callback', @(~,~) delete_last_channel());

    % Channel summary listbox
    h_chan_list = uicontrol('Parent', cool_panel, 'Style', 'listbox', ...
        'Units','normalized','Position',[CLX 0.02 0.94 crow_h+0.01], ...
        'String',{'(no channels)'}, ...
        'BackgroundColor',[0.10 0.10 0.10],'ForegroundColor',[0.80 0.80 0.80], ...
        'FontSize',7,'FontName','Courier');

    %% --- Done button (bottom of right panel, outside cool_panel) ---
    uicontrol('Parent', panel, ...
        'Style','pushbutton', ...
        'Units','normalized', ...
        'Position',[0.05 0.02 0.90 0.055], ...  % sits below coolant panel
        'String','DONE', ...
        'BackgroundColor',[0.20 0.55 0.20],'ForegroundColor','w', ...
        'FontSize',13,'FontWeight','bold', ...
        'Callback', @(~,~) close(fig));

    %% --- Status bar ---
    status_lbl = uicontrol('Parent', fig, ...
        'Style','text','Units','normalized', ...
        'Position',[0.01 0.005 0.72 0.025], ...
        'String','Click a volume to select it.', ...
        'HorizontalAlignment','left', ...
        'BackgroundColor','k','ForegroundColor',[0.70 0.70 0.70],'FontSize',9);

    %% ===================================================================
    %  DRAW MESH  — one patch per volume
    %% ===================================================================
    patch_handles = gobjects(nVol, 1);
    for i = 1:nVol
        v    = mesh.volumes(i).id;
        fv   = mesh.surf_faces(face_vol == v, :);
        ph   = trisurf(fv, node(:,1), node(:,2), node(:,3), ...
            'FaceColor', vol_colors(i,:), 'EdgeColor', edge_col, ...
            'FaceAlpha', 1.0, 'Parent', ax);
        ph.ButtonDownFcn = @(~,~) select_volume(i);
        patch_handles(i) = ph;
    end

    % Highlight overlay
    hl_ph = trisurf(mesh.surf_faces(face_vol==mesh.volumes(1).id,:), ...
        node(:,1), node(:,2), node(:,3), ...
        'FaceColor','none','EdgeColor',[1 1 0],'LineWidth',0.3, ...
        'Parent',ax,'Visible','off','HitTest','off');

    %% ===================================================================
    %  STATE
    %% ===================================================================
    sel = 1;   % currently selected volume index
    select_volume(1);   % seed UI with volume 1

    %% ===================================================================
    %  WAIT
    %% ===================================================================
    fprintf('\n  [setup_volumes]  Configure each volume then click DONE.\n\n');
    waitfor(fig);

    %% ===================================================================
    %  FINALISE
    %% ===================================================================
    for i = 1:nVol
        if mesh.volumes(i).coolant && ~isempty(mesh.volumes(i).x_c)
            mesh.volumes(i).h_coolant = dittus_boelter(mesh.volumes(i), materials);
        else
            mesh.volumes(i).h_coolant = [];
        end
        mesh.elem_mat(mesh.elem_vol == mesh.volumes(i).id) = mesh.volumes(i).material;
    end

    fprintf('========================================\n');
    fprintf('  All %d volumes configured.\n', nVol);
    fprintf('========================================\n\n');

    fprintf('Writing configured mesh to cache: %s\n', meshparams.mesh_cache);
    save(meshparams.mesh_cache, 'mesh', '-v7.3');
    fprintf('Mesh cache updated.\n');


    % =================================================================
    %  NESTED CALLBACKS
    % =================================================================

    function select_volume(i)
        % Flush any pending edits from the previously selected volume
        if sel ~= i
            flush_panel_to_vol(sel);
        end
        sel = i;

        % Update highlight
        v  = mesh.volumes(i).id;
        fv = mesh.surf_faces(face_vol == v, :);
        set(hl_ph, 'Faces', fv, 'Vertices', node, 'Visible', 'on');
        uistack(hl_ph, 'top');

        % Dim non-selected volumes, restore selected
        for k = 1:nVol
            if k == i
                set(patch_handles(k), 'FaceAlpha', 1.0, 'EdgeAlpha', 1.0);
            else
                set(patch_handles(k), 'FaceAlpha', 0.18, 'EdgeAlpha', 0.3);
            end
        end

        % Load volume data into panel
        load_vol_to_panel(i);

        % Refresh channel list and channel preview
        redraw_channels(i);

        vol_coords = node(unique(fv(:)), :);
        x_range    = [min(vol_coords(:,1)), max(vol_coords(:,1))];
        R_range    = [min(sqrt(vol_coords(:,2).^2 + vol_coords(:,3).^2)), ...
                      max(sqrt(vol_coords(:,2).^2 + vol_coords(:,3).^2))];

        set(vol_list, 'Value', i);
        set(status_lbl, 'String', sprintf( ...
            'Vol %d  |  X: %.1f–%.1f mm  R: %.1f–%.1f mm  |  %d tets', ...
            v, x_range(1), x_range(2), R_range(1), R_range(2), mesh.volumes(i).n_elem));
        drawnow;
    end

    function load_vol_to_panel(i)
        vol = mesh.volumes(i);

        % Material dropdown — find position of current material in solid_mats
        [~, pos] = ismember(vol.material, solid_mats);
        if pos == 0; pos = 1; end
        set(h_mat, 'Value', pos);

        set(h_tinit,       'String', num2str(vol.T_init));
        set(h_consttemp,   'Value',  double(vol.const_temp));
        set(h_coolant_chk, 'Value',  double(vol.coolant));

        % Coolant material dropdown
        if ~isempty(fluid_mats)
            [~, cpos] = ismember(vol.coolant_material, fluid_mats);
            if cpos == 0; cpos = 1; end
            set(h_cmat, 'Value', cpos);
        end

        T_cool_val = 300;
        if ~isempty(vol.T_coolant); T_cool_val = vol.T_coolant; end
        set(h_tcool, 'String', num2str(T_cool_val));

        toggle_coolant_panel(vol.coolant);
        update_chan_list(i);
    end

    function flush_panel_to_vol(i)
        % Read panel fields back into mesh.volumes(i)
        mat_pos  = get(h_mat, 'Value');
        mesh.volumes(i).material   = solid_mats(mat_pos);
        mesh.volumes(i).T_init     = safe_double(get(h_tinit,'String'), 300, 0, 1e5);
        mesh.volumes(i).const_temp = logical(get(h_consttemp, 'Value'));
        mesh.volumes(i).coolant    = logical(get(h_coolant_chk,'Value'));

        if ~isempty(fluid_mats)
            cmat_pos = get(h_cmat, 'Value');
            mesh.volumes(i).coolant_material = fluid_mats(cmat_pos);
        end
        mesh.volumes(i).T_coolant = safe_double(get(h_tcool,'String'), 300, 0, 1e5);
    end

    function field_changed()
        flush_panel_to_vol(sel);
    end

    function toggle_coolant_panel(on)
        if on
            set(cool_panel, 'Visible', 'on');
        else
            set(cool_panel, 'Visible', 'off');
        end
        mesh.volumes(sel).coolant = logical(on);
    end

    function add_channel()
        flush_panel_to_vol(sel);

        V_c = safe_double(get(h_Vc,'String'), NaN, 0,   1000);
        D_c = safe_double(get(h_Dc,'String'), NaN, 0,   1000);
        R_c = safe_double(get(h_Rc,'String'), NaN, 0,  10000);
        x_c = safe_double(get(h_xc,'String'), NaN,-10000,10000);

        if any(isnan([V_c D_c R_c x_c]))
            set(status_lbl,'String','  ⚠  Invalid channel value — check fields.');
            return;
        end

        % Bounds check against volume extents
        v      = mesh.volumes(sel).id;
        fv     = mesh.surf_faces(face_vol == v, :);
        vc     = node(unique(fv(:)), :);
        x_rng  = [min(vc(:,1)), max(vc(:,1))];
        R_rng  = [min(sqrt(vc(:,2).^2+vc(:,3).^2)), max(sqrt(vc(:,2).^2+vc(:,3).^2))];
        r      = D_c / 2;

        warn = '';
        if (x_c-r) < x_rng(1) || (x_c+r) > x_rng(2)
            warn = sprintf('  ⚠  x_c±r [%.1f, %.1f] outside X bounds [%.1f, %.1f] mm.', ...
                x_c-r, x_c+r, x_rng(1), x_rng(2));
        end
        if (R_c-r) < R_rng(1) || (R_c+r) > R_rng(2)
            warn = [warn, sprintf('  ⚠  R_c±r outside R bounds.')];
        end
        if ~isempty(warn)
            set(status_lbl,'String', warn);
            return;
        end

        mesh.volumes(sel).V_c(end+1) = V_c;
        mesh.volumes(sel).D_c(end+1) = D_c;
        mesh.volumes(sel).R_c(end+1) = R_c;
        mesh.volumes(sel).x_c(end+1) = x_c;

        update_chan_list(sel);
        redraw_channels(sel);
        set(status_lbl,'String', sprintf('Channel %d added.', ...
            numel(mesh.volumes(sel).x_c)));
        fprintf('  Vol %d channel %d: V=%.1f m/s  D=%.1f mm  R_c=%.1f mm  x_c=%.1f mm\n', ...
            mesh.volumes(sel).id, numel(mesh.volumes(sel).x_c), V_c, D_c, R_c, x_c);
    end

    function delete_last_channel()
        if isempty(mesh.volumes(sel).x_c)
            set(status_lbl,'String','  No channels to delete.');
            return;
        end
        mesh.volumes(sel).V_c(end) = [];
        mesh.volumes(sel).D_c(end) = [];
        mesh.volumes(sel).R_c(end) = [];
        mesh.volumes(sel).x_c(end) = [];
        update_chan_list(sel);
        redraw_channels(sel);
        set(status_lbl,'String','Last channel deleted.');
    end

    function update_chan_list(i)
        nC = numel(mesh.volumes(i).x_c);
        if nC == 0
            set(h_chan_list,'String',{'(no channels)'});
            return;
        end
        strs = cell(nC,1);
        for c = 1:nC
            strs{c} = sprintf('Ch%d  V=%.1f  D=%.1f  R=%.1f  x=%.1f', ...
                c, mesh.volumes(i).V_c(c), mesh.volumes(i).D_c(c), ...
                mesh.volumes(i).R_c(c), mesh.volumes(i).x_c(c));
        end
        set(h_chan_list,'String',strs);
    end

    function redraw_channels(i)
        % Remove any existing channel line objects then redraw
        delete(findobj(ax, 'Tag', 'chan_preview'));

        vol  = mesh.volumes(i);
        nC   = numel(vol.x_c);
        if nC == 0; return; end

        sym   = mesh.symmetry;
        theta = linspace(0, 2*pi, 128);

        for c = 1:nC
            r  = vol.D_c(c) / 2;
            cx = vol.x_c(c) + r * cos(theta);
            cz = vol.R_c(c) + r * sin(theta);

            plot3(ax, cx, zeros(size(theta)),  cz, '-', ...
                'Color',[1 1 0],'LineWidth',2,'Tag','chan_preview');
            if ~strcmp(sym,'quarter')
                plot3(ax, cx, zeros(size(theta)), -cz, '-', ...
                    'Color',[1 1 0],'LineWidth',2,'Tag','chan_preview');
            end
        end
        drawnow;
    end
end


% =========================================================================
%  SMALL HELPERS
% =========================================================================
function make_label(parent, str, x, y, w, h)
    uicontrol('Parent', parent, 'Style', 'text', ...
        'Units', 'normalized', 'Position', [x y w h], ...
        'String', str, 'HorizontalAlignment', 'right', ...
        'BackgroundColor', [0.10 0.10 0.10], ...
        'ForegroundColor', [0.80 0.80 0.80], 'FontSize', 9);
end

function make_label_left(parent, str, x, y, w, h)
    uicontrol('Parent', parent, 'Style', 'text', ...
        'Units', 'normalized', 'Position', [x y w h], ...
        'String', str, 'HorizontalAlignment', 'left', ...
        'BackgroundColor', [0.10 0.10 0.10], ...
        'ForegroundColor', [0.80 0.80 0.80], 'FontSize', 9);
end

function val = safe_double(str, default, lo, hi)
    val = str2double(str);
    if isnan(val) || val < lo || val > hi
        val = default;
    end
end

function style_dark(ax, fig)
    ax.Color     = 'k'; ax.XColor = 'w'; ax.YColor = 'w'; ax.ZColor = 'w';
    ax.GridColor = [0.3 0.3 0.3]; grid(ax,'on'); ax.GridAlpha = 0.6;
    ax.Title.Color  = 'w';
    ax.XLabel.Color = 'w'; ax.YLabel.Color = 'w'; ax.ZLabel.Color = 'w';
    if nargin >= 2; fig.Color = 'k'; end
end

function colors = distinguishable_colors(n)
    base = [0.85 0.20 0.20; 0.90 0.50 0.15; 0.85 0.80 0.10;
            0.30 0.70 0.25; 0.10 0.55 0.80; 0.15 0.25 0.75;
            0.55 0.20 0.80; 0.85 0.30 0.65; 0.15 0.70 0.65;
            0.60 0.35 0.20; 0.50 0.50 0.50; 0.95 0.65 0.75];
    colors = base(mod((0:n-1)', size(base,1)) + 1, :);
end
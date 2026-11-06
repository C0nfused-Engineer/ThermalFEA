function ThermalFEA_GUI()
% THERMALFEA_GUI  GUI launcher for the ThermalFEA rocket engine thermal
%                 analysis pipeline.
%
%   Opens a single persistent uifigure.  The figure starts on a splash/
%   project screen; creating or opening a project swaps the same figure's
%   contents over to the main tabbed workspace — no new windows are ever
%   spawned, so there is exactly one ThermalFEA window for the lifetime
%   of the session:
%
%     Control Panel | Settings | Simulation | Cache | Run | Results
%
%   Cache files are stored per-project in <project_dir>/cache/ and are
%   automatically invalidated by input-hash comparison (see tfea_cache.m).
%   New projects now ask for BOTH a name and a location; the project
%   folder and its cache/ subfolder are created immediately on "Create
%   Project" rather than being created lazily the first time something
%   is cached.

    gui_dir = fileparts(mfilename('fullpath'));
    % addpath (not just cd) so tfea_cache.m, gmsh_load.m, etc. stay
    % resolvable even after a uigetdir/uigetfile dialog changes MATLAB's
    % current folder as a side effect (it does, on most platforms).
    addpath(gui_dir);
    cd(gui_dir);
    fig = uifigure('CloseRequestFcn', @onClose);
    fig.UserData = struct('project_dir', '', 'project_file', '');
    show_splash(fig);
end

function restore_gui_dir()
% Call after any uigetdir/uigetfile/uiputfile dialog.  Those dialogs can
% silently change MATLAB's current folder to wherever the user browsed;
% this restores it so relative default paths (resources\, output\,
% cache\) and dir()-based lookups (load_materials) keep working.  Function
% resolution itself no longer depends on this (see addpath in the main
% entry point) but the relative-path behavior still does.
    gui_dir = fileparts(mfilename('fullpath'));
    if ~isempty(gui_dir) && exist(gui_dir, 'dir')
        cd(gui_dir);
    end
end

function center_figure(fig, w, h)
% Resize the (already-created) figure to w x h and centre it on screen.
    ss = get(0, 'ScreenSize');
    x  = round((ss(3) - w) / 2);
    y  = round((ss(4) - h) / 2);
    fig.Position = [x y w h];
end


% =========================================================================
%  SPLASH  —  New / Load Project   (screen 1 of the single shared figure)
% =========================================================================
function show_splash(fig)
    C = colors();

    delete(fig.Children);
    fig.Name   = 'ThermalFEA';
    fig.Color  = C.bg;
    fig.Resize = 'off';
    center_figure(fig, 600, 500);

    % Title banner
    uilabel(fig, ...
        'Text',            'ThermalFEA', ...
        'Position',        [0 410 600 60], ...
        'FontSize',        36, ...
        'FontWeight',      'bold', ...
        'FontColor',       C.accent, ...
        'BackgroundColor', 'none', ...
        'HorizontalAlignment', 'center');

    uilabel(fig, ...
        'Text',            'Rocket Engine Thermal Analysis', ...
        'Position',        [0 380 600 30], ...
        'FontSize',        14, ...
        'FontColor',       C.dim, ...
        'BackgroundColor', 'none', ...
        'HorizontalAlignment', 'center');

    % Separator
    uilabel(fig, 'Text', '', ...
        'Position', [50 372 500 2], 'BackgroundColor', C.panel);

    % ---- New project ------------------------------------------------
    uilabel(fig, 'Text', 'New Project', ...
        'Position', [50 340 500 22], ...
        'FontSize', 12, 'FontWeight', 'bold', ...
        'FontColor', C.fg, 'BackgroundColor', 'none');

    uilabel(fig, 'Text', 'Project Name', ...
        'Position', [50 323 120 16], ...
        'FontSize', 9, 'FontColor', C.dim, 'BackgroundColor', 'none');

    name_field = uieditfield(fig, 'text', ...
        'Value', '', ...
        'Placeholder', 'e.g. plasma_torch_v3', ...
        'Position', [50 298 300 28], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg, ...
        'FontSize', 11, ...
        'Tag', 'new_project_name');

    uilabel(fig, 'Text', 'Location', ...
        'Position', [50 263 120 16], ...
        'FontSize', 9, 'FontColor', C.dim, 'BackgroundColor', 'none');

    gui_dir      = fileparts(mfilename('fullpath'));
    default_root = fullfile(gui_dir, 'projects');

    loc_field = uieditfield(fig, 'text', ...
        'Value', default_root, ...
        'Placeholder', 'Folder that will contain the project', ...
        'Position', [50 238 300 28], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg, ...
        'FontSize', 11, ...
        'Tag', 'new_project_location');

    uibutton(fig, 'push', 'Text', 'Browse…', ...
        'Position', [360 238 190 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'FontSize', 11, ...
        'ButtonPushedFcn', @(~,~) browse_new_project_location(loc_field));

    % Created last, once both fields it captures already exist — MATLAB
    % anonymous functions bind their workspace at creation time, so
    % name_field/loc_field must predate this handle.
    uibutton(fig, 'push', 'Text', '✚  Create Project', ...
        'Position', [360 298 190 28], ...
        'BackgroundColor', C.green, 'FontColor', [1 1 1], ...
        'FontSize', 11, 'FontWeight', 'bold', ...
        'ButtonPushedFcn', @(~,~) new_project(fig, name_field, loc_field));

    uilabel(fig, ...
        'Text', 'Creates <Location>\<Name>\ with a cache\ subfolder ready to go.', ...
        'Position', [50 214 500 18], ...
        'FontSize', 9, 'FontColor', C.dim, 'BackgroundColor', 'none');

    % ---- Load existing ------------------------------------------------
    uilabel(fig, 'Text', '', ...
        'Position', [50 202 500 2], 'BackgroundColor', C.panel);

    uilabel(fig, 'Text', 'Open Existing Project', ...
        'Position', [50 172 500 22], ...
        'FontSize', 12, 'FontWeight', 'bold', ...
        'FontColor', C.fg, 'BackgroundColor', 'none');

    uibutton(fig, 'push', 'Text', '📂  Open .tfea file…', ...
        'Position', [50 132 220 36], ...
        'BackgroundColor', C.accent, 'FontColor', [1 1 1], ...
        'FontSize', 12, ...
        'ButtonPushedFcn', @(~,~) load_project_dialog(fig));

    % Recent projects list placeholder
    lbl_recent = uilabel(fig, ...
        'Text', 'Recent: none', ...
        'Position', [50 87 500 34], ...
        'FontSize', 10, 'FontColor', C.dim, ...
        'BackgroundColor', 'none', ...
        'Tag', 'recent_label');

    % Try to populate recent — guard against legacy/corrupt .tfea files
    last_proj_path = '';
    if exist('last_project.tfea', 'file')
        try
            s = load('last_project.tfea', '-mat');
            if isfield(s, 'project_path') && ~isempty(s.project_path)
                last_proj_path = s.project_path;
            end
        catch
            % Legacy file from old GUI is not a valid MAT-file — delete it.
            try; delete('last_project.tfea'); catch; end
        end
    end
    if ~isempty(last_proj_path)
        lbl_recent.Text = sprintf('Recent: %s', last_proj_path);
        uibutton(fig, 'push', 'Text', '↩  Reopen Last', ...
            'Position', [50 52 180 30], ...
            'BackgroundColor', C.btn, 'FontColor', C.fg, ...
            'FontSize', 11, ...
            'ButtonPushedFcn', @(~,~) reopen_last(fig, last_proj_path));
    end

    % Version footer
    uilabel(fig, 'Text', 'v2.1', ...
        'Position', [0 10 600 20], ...
        'FontSize', 9, 'FontColor', C.dim, ...
        'BackgroundColor', 'none', 'HorizontalAlignment', 'center');
end

function browse_new_project_location(loc_field)
    start_dir = loc_field.Value;
    if isempty(start_dir) || ~exist(start_dir, 'dir')
        start_dir = pwd;
    end
    d = uigetdir(start_dir, 'Choose a location for the new project');
    restore_gui_dir();
    if isequal(d, 0); return; end
    loc_field.Value = d;
end

function new_project(fig, name_field, loc_field)
    proj_name = strtrim(name_field.Value);
    if isempty(proj_name)
        uialert(fig, 'Please enter a project name.', 'New Project');
        return;
    end
    % Sanitise: replace spaces/illegal chars with underscores
    proj_name = regexprep(proj_name, '[^\w\-]', '_');

    loc = strtrim(loc_field.Value);
    if isempty(loc)
        uialert(fig, 'Please choose a location for the project.', 'New Project');
        return;
    end
    if ~exist(loc, 'dir')
        choice = uiconfirm(fig, ...
            sprintf('Location does not exist:\n%s\n\nCreate it?', loc), ...
            'Location Not Found', ...
            'Options', {'Create It', 'Cancel'}, ...
            'DefaultOption', 1, 'CancelOption', 2);
        if strcmp(choice, 'Cancel'); return; end
        mkdir(loc);
    end

    proj_dir = fullfile(loc, proj_name);
    if exist(proj_dir, 'dir')
        choice = uiconfirm(fig, ...
            sprintf('Folder "%s" already exists.\nOpen it as an existing project?', proj_name), ...
            'Project Exists', ...
            'Options', {'Open Existing', 'Cancel'}, ...
            'DefaultOption', 1, 'CancelOption', 2);
        if strcmp(choice, 'Cancel'); return; end
    else
        mkdir(proj_dir);
    end

    % Always ensure both the cache folder AND the output folder (used for
    % GIF exports) exist right away, rather than waiting for the first
    % write to lazily create them — makes the on-disk project layout
    % immediately visible and predictable.
    cache_dir = fullfile(proj_dir, 'cache');
    if ~exist(cache_dir, 'dir')
        mkdir(cache_dir);
    end
    output_dir = fullfile(proj_dir, 'output');
    if ~exist(output_dir, 'dir')
        mkdir(output_dir);
    end

    open_main(fig, proj_dir, '');
end

function load_project_dialog(fig)
    [f, d] = uigetfile('*.tfea', 'Open project file');
    restore_gui_dir();
    if isequal(f, 0); return; end
    open_main(fig, '', fullfile(d, f));
end

function reopen_last(fig, proj_path)
    open_main(fig, '', proj_path);
end


% =========================================================================
%  MAIN WORKSPACE   (screen 2 of the single shared figure)
% =========================================================================
function open_main(fig, project_dir, project_file)
    C = colors();

    delete(fig.Children);
    fig.Name   = 'ThermalFEA  —  Rocket Engine Thermal Analysis';
    fig.Color  = C.bg;
    fig.Resize = 'on';
    center_figure(fig, 1200, 780);

    % ---- Initialise app state -------------------------------------------
    app.fig          = fig;
    app.project_dir  = project_dir;
    app.project_file = project_file;
    app.mesh         = [];
    app.asm          = [];
    app.fz           = [];
    app.hist         = [];
    app.face         = [];
    app.materials    = load_materials();
    app.abort_flag   = false;
    app.meshparams   = default_meshparams();
    app.simparams    = default_simparams();

    % ---- Tab group -------------------------------------------------------
    tg = uitabgroup(fig, 'Position', [0 0 1200 780]);

    tab_ctrl   = uitab(tg, 'Title', '🏠  Control',    'BackgroundColor', C.bg);
    tab_set    = uitab(tg, 'Title', '⚙  Settings',   'BackgroundColor', C.bg);
    tab_sim    = uitab(tg, 'Title', '🔥  Simulation', 'BackgroundColor', C.bg);
    tab_cache  = uitab(tg, 'Title', '💾  Cache',      'BackgroundColor', C.bg);
    tab_run    = uitab(tg, 'Title', '▶  Run',         'BackgroundColor', C.bg);
    tab_result = uitab(tg, 'Title', '📊  Results',    'BackgroundColor', C.bg);

    app = build_control_tab (app, tab_ctrl);
    app = build_settings_tab(app, tab_set);
    app = build_sim_tab     (app, tab_sim);
    app = build_cache_tab   (app, tab_cache);
    app = build_run_tab     (app, tab_run);
    app = build_result_tab  (app, tab_result);

    fig.UserData = app;

    % ---- Load project if specified --------------------------------------
    if ~isempty(project_file) && exist(project_file, 'file')
        load_project(fig, project_file);
    elseif ~isempty(project_dir)
        % New project: set cache paths relative to project dir
        app = fig.UserData;
        app.project_dir = project_dir;
        app.meshparams.mesh_cache      = fullfile(project_dir, 'cache', 'mesh.mat');
        app.meshparams.assembly_cache  = fullfile(project_dir, 'cache', 'assembly.mat');
        app.meshparams.factor_cache    = fullfile(project_dir, 'cache', 'factorize.mat');
        app.meshparams.results_cache   = fullfile(project_dir, 'cache', 'results.mat');
        app.ui.gif_path.Value          = [fullfile(project_dir, 'output') filesep];
        fig.UserData = app;
        sync_settings_ui(fig);
    end

    % Belt-and-braces: whatever path we got here by (new project, opened
    % .tfea file, or "Reopen Last"), guarantee the cache AND output
    % folders exist before the pipeline or a GIF export ever tries to
    % write to them.
    app = fig.UserData;
    if isfield(app, 'project_dir') && ~isempty(app.project_dir)
        cache_dir = fullfile(app.project_dir, 'cache');
        if ~exist(cache_dir, 'dir')
            mkdir(cache_dir);
        end
        output_dir = fullfile(app.project_dir, 'output');
        if ~exist(output_dir, 'dir')
            mkdir(output_dir);
        end
    end

    refresh_cache_status(fig);
    update_control_status(fig);
end


% =========================================================================
%  TAB 1 — CONTROL PANEL
% =========================================================================
function app = build_control_tab(app, tab)
    C  = colors();
    W  = 1180;   % usable width

    % Header banner
    uilabel(tab, 'Text', 'Project Control', ...
        'Position', [16 720 500 30], ...
        'FontSize', 18, 'FontWeight', 'bold', ...
        'FontColor', C.accent, 'BackgroundColor', 'none');

    % Project path display
    uilabel(tab, 'Text', 'Project', ...
        'Position', [16 692 80 20], ...
        'FontSize', 10, 'FontColor', C.dim, 'BackgroundColor', 'none');
    app.ui.ctrl_project_lbl = uilabel(tab, ...
        'Text', '(no project)', ...
        'Position', [96 690 820 22], ...
        'FontSize', 11, 'FontColor', C.fg, 'BackgroundColor', 'none', ...
        'Tag', 'ctrl_project_lbl');

    uibutton(tab, 'push', 'Text', '🏠  Switch Project', ...
        'Position', [800 688 130 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) confirm_switch_project(app.fig));
    uibutton(tab, 'push', 'Text', '💾  Save', ...
        'Position', [936 688 100 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) save_project_cb(app.fig));
    uibutton(tab, 'push', 'Text', '📂  Save As…', ...
        'Position', [1042 688 128 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) save_project_as_cb(app.fig));

    % Separator
    uilabel(tab, 'Text', '', 'Position', [16 680 W-32 2], 'BackgroundColor', C.panel);

    % ---- Pipeline stage cards -------------------------------------------
    stages = { ...
        '1',  '🔷  Mesh & Geometry', ...
            'Generate or load the tetrahedral mesh from the STEP file via Gmsh.', ...
            'mesh', C.accent; ...
        '2',  '📦  Volume Configuration', ...
            'Assign materials and coolant channels to each mesh volume.  Opens an interactive window.', ...
            'volumes', [0.35 0.25 0.80]; ...
        '3',  '🏷  Surface Classification', ...
            'Label surface regions with boundary conditions (Bartz, coolant, arc, ambient, insulated).', ...
            'classify', C.accent; ...
        '4',  '🔩  Assembly', ...
            'Assemble conductance K, mass M, and forcing f matrices with all BCs applied.', ...
            'assembly', [0.70 0.45 0.10]; ...
        '5',  '⚡  Factorize', ...
            'Form the time-stepping system and compute the incomplete Cholesky preconditioner.', ...
            'factorize', [0.70 0.45 0.10]; ...
    };

    for i = 1:size(stages, 1)
        y = 648 - (i-1)*118;
        build_stage_card(tab, C, stages(i,:), y, app.fig);
    end

    % ---- Status bar at bottom -------------------------------------------
    uilabel(tab, 'Text', '', 'Position', [16 72 W-32 2], 'BackgroundColor', C.panel);

    app.ui.ctrl_status = uilabel(tab, ...
        'Text', 'Ready.', ...
        'Position', [16 44 900 24], ...
        'FontSize', 12, 'FontColor', C.dim, 'BackgroundColor', 'none', ...
        'Tag', 'ctrl_status');

    uibutton(tab, 'push', 'Text', '▶  Run Full Pipeline', ...
        'Position', [920 36 260 40], ...
        'BackgroundColor', C.green, 'FontColor', [1 1 1], ...
        'FontSize', 14, 'FontWeight', 'bold', ...
        'ButtonPushedFcn', @(~,~) switch_to_run(app.fig));
end

function build_stage_card(tab, C, stage_info, y, fig)
% y is the baseline reference.  Panel spans [y-106 .. y+14] (height=120).
%   title at y-14, lamp at y-10, desc at y-44, button at y-80
    num   = stage_info{1};
    title = stage_info{2};
    desc  = stage_info{3};
    tag   = stage_info{4};
    col   = stage_info{5};

    % Card background panel — height=120 to encompass title at y-14..y+12 and lamp at y-10..y+6
    uipanel(tab, 'BackgroundColor', C.panel, ...
        'BorderType', 'none', 'Position', [16 y-106 1168 120]);

    % Number bubble — top-left inside card
    uilabel(tab, 'Text', num, ...
        'Position', [28 y-12 32 26], ...
        'FontSize', 16, 'FontWeight', 'bold', ...
        'FontColor', col, 'BackgroundColor', 'none', ...
        'HorizontalAlignment', 'center');

    % Stage title
    uilabel(tab, 'Text', title, ...
        'Position', [68 y-14 520 26], ...
        'FontSize', 13, 'FontWeight', 'bold', ...
        'FontColor', C.fg, 'BackgroundColor', 'none');

    % Status lamp + label — right side
    lamp = uilamp(tab, 'Color', [0.4 0.4 0.4], ...
        'Position', [950 y-10 16 16]);
    lamp.Tag = ['ctrl_lamp_' tag];

    status_lbl = uilabel(tab, 'Text', 'Not run', ...
        'Position', [974 y-14 200 22], ...
        'FontSize', 11, 'FontColor', C.dim, 'BackgroundColor', 'none');
    status_lbl.Tag = ['ctrl_status_' tag];

    % Description
    uilabel(tab, 'Text', desc, ...
        'Position', [68 y-44 860 28], ...
        'FontSize', 10, 'FontColor', C.dim, ...
        'BackgroundColor', 'none', 'WordWrap', 'on');

    % Action button — bottom-left inside card
    switch tag
        case 'mesh'
            uibutton(tab, 'push', 'Text', '↻  Re-mesh', ...
                'Position', [68 y-80 130 26], ...
                'BackgroundColor', C.btn, 'FontColor', C.fg, ...
                'ButtonPushedFcn', @(~,~) invalidate_and_note(fig, 'mesh'));
        case 'volumes'
            uibutton(tab, 'push', 'Text', '📦  Open Volume Setup', ...
                'Position', [68 y-80 200 26], ...
                'BackgroundColor', [0.35 0.25 0.70], 'FontColor', [1 1 1], ...
                'ButtonPushedFcn', @(~,~) open_volume_setup(fig));
        case 'classify'
            uibutton(tab, 'push', 'Text', '🏷  Open Region Classifier', ...
                'Position', [68 y-80 220 26], ...
                'BackgroundColor', C.accent, 'FontColor', [1 1 1], ...
                'ButtonPushedFcn', @(~,~) open_classifier(fig));
        case {'assembly', 'factorize'}
            uibutton(tab, 'push', 'Text', '🗑  Invalidate Cache', ...
                'Position', [68 y-80 180 26], ...
                'BackgroundColor', C.warn, 'FontColor', [1 1 1], ...
                'ButtonPushedFcn', @(~,~) invalidate_and_note(fig, tag));
    end
end

function switch_to_run(fig)
    tg = findobj(fig, 'Type', 'uitabgroup');
    if ~isempty(tg)
        % Run tab is index 5
        tg.SelectedTab = tg.Children(5);
    end
    run_pipeline(fig);
end

function invalidate_and_note(fig, stage)
    app = fig.UserData;
    tfea_cache('delete_downstream', app.project_dir, stage);
    refresh_cache_status(fig);
    update_control_status(fig);
    log_msg(fig, '  Cache invalidated from stage: %s', stage);
end

function confirm_switch_project(fig)
% Return to the splash/project screen in the SAME figure.  Offers to save
% first since switching tears down the current tab set.
    choice = uiconfirm(fig, ...
        'Switch to a different project?  Unsaved parameter changes will be lost unless you save first.', ...
        'Switch Project', ...
        'Options', {'Save & Switch', 'Discard & Switch', 'Cancel'}, ...
        'DefaultOption', 1, 'CancelOption', 3);
    switch choice
        case 'Save & Switch'
            save_project_cb(fig);
            show_splash(fig);
        case 'Discard & Switch'
            show_splash(fig);
        otherwise
            % Cancel — stay put.
    end
end


% =========================================================================
%  TAB 2 — SETTINGS  (geometry, paths, solver options)
% =========================================================================
function app = build_settings_tab(app, tab)
    C   = colors();
    px  = 20;
    FRH = 52;
    SRH = 36;
    SEC = 28;
    GAP = 10;

    y = 710;

    % ---- Section: Project -----------------------------------------------
    section_label(tab, '  Project', px, y, 300, SEC, C);
    y = y - FRH;
    app.ui.project_dir_edit = labeled_edit(tab, 'Project folder', px, y, 680, '', C);
    uibutton(tab, 'push', 'Text', 'Browse…', ...
        'Position', [px+688 y 100 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) browse_project_dir(app.fig));

    % ---- Section: Geometry ---------------------------------------------
    y = y - (GAP + SEC + FRH*0 + 10);
    section_label(tab, '  Geometry & Mesh', px, y, 400, SEC, C);

    y = y - FRH;
    app.ui.step_path = labeled_edit(tab, 'STEP file path', px, y, 720, app.meshparams.step_path, C);
    uibutton(tab, 'push', 'Text', 'Browse…', ...
        'Position', [px+728 y 100 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) browse_step(app.fig));

    y = y - FRH;
    app.ui.gmsh_exe = labeled_edit(tab, 'Gmsh executable', px, y, 720, app.meshparams.gmsh_exe, C);
    uibutton(tab, 'push', 'Text', 'Browse…', ...
        'Position', [px+728 y 100 28], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) browse_gmsh(app.fig));

    y = y - SRH;
    lbl(tab, 'Model symmetry', px, y, 140, 26, C);
    app.ui.symmetry = uidropdown(tab, ...
        'Items', {'full (360°)', 'half (180° +Y)', 'quarter (90° +Y+Z)'}, ...
        'Value', 'quarter (90° +Y+Z)', ...
        'Position', [px+148 y 220 28], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg);

    lbl(tab, 'Max elem vol (mm³)', px+400, y, 160, 26, C);
    app.ui.gmsh_max_vol = uieditfield(tab, 'numeric', ...
        'Value', app.meshparams.gmsh_max_vol, ...
        'Position', [px+564 y 90 28], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg, ...
        'Limits', [0.001 10], 'LowerLimitInclusive', 'off');

    lbl(tab, 'Region thresh (°)', px+670, y, 150, 26, C);
    app.ui.region_thresh = uieditfield(tab, 'numeric', ...
        'Value', app.meshparams.region_thresh, ...
        'Position', [px+820 y 80 28], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg, ...
        'Limits', [1 89]);

    % ---- Section: Cache paths -------------------------------------------
    y = y - (GAP + SEC + 10);
    section_label(tab, '  Cache File Paths', px, y, 400, SEC, C);

    cache_fields = { ...
        'Mesh cache (.mat)',          'mesh_cache'; ...
        'Assembly cache (.mat)',      'assembly_cache'; ...
        'Factorization cache (.mat)', 'factor_cache'; ...
        'Results cache (.mat)',       'results_cache'; ...
    };
    for i = 1:size(cache_fields, 1)
        y = y - FRH;
        app.ui.(cache_fields{i,2}) = labeled_edit(tab, cache_fields{i,1}, px, y, 700, ...
            app.meshparams.(cache_fields{i,2}), C);
    end

    % ---- Apply button ---------------------------------------------------
    y = y - (SRH + 4);
    uibutton(tab, 'push', 'Text', '✔  Apply Settings', ...
        'Position', [px y 160 34], ...
        'BackgroundColor', C.green, 'FontColor', [1 1 1], 'FontWeight', 'bold', ...
        'ButtonPushedFcn', @(~,~) apply_settings(app.fig));

    uibutton(tab, 'push', 'Text', '↺  Reset to Defaults', ...
        'Position', [px+176 y 160 34], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) reset_settings(app.fig));
end


% =========================================================================
%  TAB 3 — SIMULATION PARAMETERS
% =========================================================================
function app = build_sim_tab(app, tab)
    C  = colors();
    s  = app.simparams;

    lx = 16; rx = 580;
    py = 700;

    section_label(tab, '  Time Integration', lx, py-30, 300, 22, C);

    lbl(tab,'Simulation end (s)',lx,py-65,180,22,C);
    app.ui.t_end = num_edit(tab, s.t_end, lx+184, py-65, 100, C);

    lbl(tab,'Time step dt (s)',lx,py-100,180,22,C);
    app.ui.dt = num_edit(tab, s.dt, lx+184, py-100, 100, C);

    lbl(tab,'Solver type',lx,py-135,180,22,C);
    app.ui.solver_type = uidropdown(tab, 'Items', {'transient','steady'}, ...
        'Value', s.type, 'Position', [lx+184 py-135 140 26], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg);

    lbl(tab,'Save every (s)',lx,py-170,180,22,C);
    app.ui.save_every_s = num_edit(tab, s.save_every_s, lx+184, py-170, 100, C);

    section_label(tab, '  PCG Solver', lx, py-210, 300, 22, C);

    lbl(tab,'Tolerance',lx,py-245,180,22,C);
    app.ui.pcg_tol = num_edit(tab, s.pcg_tol, lx+184, py-245, 120, C);

    lbl(tab,'Max iterations',lx,py-280,180,22,C);
    app.ui.pcg_maxit = num_edit(tab, s.pcg_maxit, lx+184, py-280, 120, C);

    lbl(tab,'iChol drop tolerance',lx,py-315,180,22,C);
    app.ui.ichol_droptol = num_edit(tab, s.ichol_droptol, lx+184, py-315, 120, C);

    % ---- Ambient --------------------------------------------------------
    section_label(tab, '  Ambient Convection', lx, py-355, 300, 22, C);
    lbl(tab,'h_amb (W/m²K)  [0 = off]', lx, py-390, 210, 22, C);
    app.ui.h_amb = num_edit(tab, s.h_amb, lx+214, py-390, 100, C);
    lbl(tab,'T_amb (K)', lx, py-425, 210, 22, C);
    app.ui.T_amb = num_edit(tab, s.T_amb, lx+214, py-425, 100, C);

    % ---- Arc ------------------------------------------------------------
    section_label(tab, '  DC Arc Heating', lx, py-465, 300, 22, C);
    lbl(tab,'Arc voltage V (V)', lx, py-500, 200, 22, C);
    app.ui.v_arc = num_edit(tab, s.v_arc, lx+204, py-500, 100, C);
    lbl(tab,'Arc current I (A)', lx, py-535, 200, 22, C);
    app.ui.I_arc = num_edit(tab, s.I_arc, lx+204, py-535, 100, C);
    lbl(tab,'Arc area (m²)', lx, py-570, 200, 22, C);
    app.ui.arc_area = num_edit(tab, 0.0007870952, lx+204, py-570, 130, C);

    % ---- Bartz (right column) -------------------------------------------
    section_label(tab, '  Bartz Convection (gas-side)', rx, py-30, 420, 22, C);
    bartz_fields = { ...
        'Throat diameter D_t (m)',    'D_t',        s.D_t; ...
        'Throat radius r_t (m)',      'r_t',        s.r_t; ...
        'Chamber pressure p_c (Pa)',  'p_c',        s.p_c; ...
        'Chamber temp T_c (K)',       'T_c',        s.T_c; ...
        'Gas temp T_gas (K)',         'T_gas',      s.T_gas; ...
        'Molar mass M_mol (kg/mol)',  'M_mol',      s.M_mol; ...
        'Gamma γ',                    'gamma',      s.gamma; ...
        'Dyn. viscosity μ (Pa·s)',    'mu',         s.mu; ...
        'Prandtl Pr',                 'Pr',         s.Pr; ...
        'Specific heat cp_g (J/kgK)','cp_g',        s.cp_g; ...
        'Wall ref. temp (K)',         'T_wall_ref', s.T_wall_ref; ...
    };
    for i = 1:size(bartz_fields,1)
        row_y = py - 65 - (i-1)*35;
        lbl(tab, bartz_fields{i,1}, rx, row_y, 240, 22, C);
        app.ui.(bartz_fields{i,2}) = num_edit(tab, bartz_fields{i,3}, rx+244, row_y, 130, C);
    end

    % ---- Coolant --------------------------------------------------------
    section_label(tab, '  Coolant', rx, py-450, 400, 22, C);
    lbl(tab,'BC mode', rx, py-485, 200, 22, C);
    app.ui.coolant_bc = uidropdown(tab, 'Items', {'robin','dirichlet'}, ...
        'Value', s.coolant_bc, 'Position', [rx+204 py-485 140 26], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg);
    lbl(tab,'Total mdot (kg/s)', rx, py-520, 200, 22, C);
    app.ui.mdot_coolant = num_edit(tab, s.mdot_coolant, rx+204, py-520, 120, C);
    lbl(tab,'T_coolant (K)', rx, py-555, 200, 22, C);
    app.ui.T_coolant = num_edit(tab, s.T_coolant, rx+204, py-555, 120, C);
    lbl(tab,'Coolant fluid (mat. index)', rx, py-590, 220, 22, C);
    app.ui.coolant_fluid = num_edit(tab, s.coolant_fluid, rx+224, py-590, 80, C);

    % ---- GIF & Apply ----------------------------------------------------
    section_label(tab, '  GIF Export', lx, py-614, 300, 22, C);
    app.ui.gif_generate = uicheckbox(tab, 'Text', 'Generate GIF on run', ...
        'Value', false, 'Position', [lx py-645 210 24], 'FontColor', C.fg);
    lbl(tab,'GIF length (s)', lx+220, py-645, 130, 22, C);
    app.ui.gif_length = num_edit(tab, s.gif_length, lx+354, py-645, 80, C);

    uibutton(tab, 'push', 'Text', '✔  Apply Simulation Params', ...
        'Position', [lx py-690 220 34], ...
        'BackgroundColor', C.green, 'FontColor', [1 1 1], 'FontWeight', 'bold', ...
        'ButtonPushedFcn', @(~,~) apply_sim(app.fig));

    uibutton(tab, 'push', 'Text', '↺  Reset to Defaults', ...
        'Position', [lx+236 py-690 180 34], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) reset_sim(app.fig));
end


% =========================================================================
%  TAB 4 — CACHE DASHBOARD
% =========================================================================
function app = build_cache_tab(app, tab)
    C = colors();
    W = 1168;

    uilabel(tab, 'Text', 'Cache Dashboard', ...
        'Position', [16 720 500 28], ...
        'FontSize', 16, 'FontWeight', 'bold', ...
        'FontColor', C.accent, 'BackgroundColor', 'none');

    uilabel(tab, ...
        'Text', ['Each cache stores the outputs of a pipeline stage together with a hash ' ...
                 'of its inputs.  If any input changes, the hash will not match and the ' ...
                 'cache is automatically considered stale.  Downstream caches are always ' ...
                 'invalidated when an upstream stage is re-run.'], ...
        'Position', [16 680 W 42], 'WordWrap', 'on', ...
        'FontColor', C.dim, 'BackgroundColor', 'none', 'FontSize', 10);

    stages = { ...
        'Mesh & Volume Setup',     'mesh', ...
            'Inputs: STEP path, Gmsh params, symmetry.  Contains: mesh topology, volume assignments, surface region labels.'; ...
        'Assembly (K, M, f)',      'assembly', ...
            'Inputs: mesh hash + all BC parameters.  Contains: conductance, mass, and forcing matrices.'; ...
        'Factorization (iChol)',   'factorize', ...
            'Inputs: assembly hash + dt, ichol_droptol.  Contains: preconditioned system for time-stepping.'; ...
        'Solve & Post-process',    'results', ...
            'Inputs: factorize hash + t_end, save_every_s.  Contains: T(t), q(t), face averages.'; ...
    };

    for i = 1:size(stages,1)
        row_y = 642 - (i-1)*148;
        build_cache_row(tab, C, stages{i,1}, stages{i,2}, stages{i,3}, row_y, i);
    end

    uibutton(tab, 'push', 'Text', '↻  Refresh Status', ...
        'Position', [16 52 160 34], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) refresh_cache_status(app.fig));

    uibutton(tab, 'push', 'Text', '🗑  Clear ALL Caches', ...
        'Position', [192 52 180 34], ...
        'BackgroundColor', C.warn, 'FontColor', [1 1 1], ...
        'ButtonPushedFcn', @(~,~) clear_all_caches(app.fig));
end

function build_cache_row(tab, C, name, stage, desc, y, idx)
    uipanel(tab, 'BackgroundColor', C.panel, ...
        'BorderType', 'none', 'Position', [16 y-106 1168 142]);

    uilabel(tab, 'Text', sprintf('%d.  %s', idx, name), ...
        'Position', [28 y+10 500 26], 'FontSize', 13, 'FontWeight', 'bold', ...
        'FontColor', C.fg, 'BackgroundColor', 'none');

    % Status lamp (existence)
    lamp = uilamp(tab, 'Color', [0.4 0.4 0.4], 'Position', [760 y+14 18 18]);
    lamp.Tag = ['cache_lamp_' stage];

    % Hash validity lamp
    lamp_h = uilamp(tab, 'Color', [0.4 0.4 0.4], 'Position', [786 y+14 18 18]);
    lamp_h.Tag = ['cache_lamp_hash_' stage];

    status_lbl = uilabel(tab, 'Text', 'Unknown', ...
        'Position', [812 y+10 340 22], 'FontColor', C.dim, 'BackgroundColor', 'none');
    status_lbl.Tag = ['cache_status_' stage];

    uilabel(tab, 'Text', desc, ...
        'Position', [28 y-34 900 48], ...
        'WordWrap', 'on', 'FontColor', C.dim, 'BackgroundColor', 'none', 'FontSize', 10);

    % Size / date line
    size_lbl = uilabel(tab, 'Text', '', ...
        'Position', [28 y-56 700 18], ...
        'FontSize', 9, 'FontColor', C.dim, 'BackgroundColor', 'none');
    size_lbl.Tag = ['cache_size_' stage];

    uibutton(tab, 'push', 'Text', '🗑  Invalidate', ...
        'Position', [28 y-92 130 28], ...
        'Tag', ['btn_invalidate_' stage], ...
        'ButtonPushedFcn', @(src,~) invalidate_cache(src), ...
        'BackgroundColor', C.warn, 'FontColor', [1 1 1]);

    uibutton(tab, 'push', 'Text', '⬇  Invalidate Downstream', ...
        'Position', [170 y-92 200 28], ...
        'Tag', ['btn_invalidate_down_' stage], ...
        'ButtonPushedFcn', @(src,~) invalidate_cache_downstream(src), ...
        'BackgroundColor', [0.45 0.22 0.12], 'FontColor', [1 1 1]);

    uibutton(tab, 'push', 'Text', '📂  Show path', ...
        'Position', [382 y-92 120 28], ...
        'Tag', ['btn_path_' stage], ...
        'ButtonPushedFcn', @(src,~) show_cache_path(src), ...
        'BackgroundColor', C.btn, 'FontColor', C.fg);
end


% =========================================================================
%  TAB 5 — RUN
% =========================================================================
function app = build_run_tab(app, tab)
    C = colors();

    stage_names = {'1. Mesh', '2. Volumes', '3. Classify', '4. Assemble', '5. Factorize', '6. Solve', '7. Post'};
    for i = 1:length(stage_names)
        x_off = 16 + (i-1)*166;
        lamp = uilamp(tab, 'Color', [0.35 0.35 0.35], 'Position', [x_off 706 16 16]);
        lamp.Tag = sprintf('run_lamp_%d', i);
        uilabel(tab, 'Text', stage_names{i}, ...
            'Position', [x_off+20 703 142 20], ...
            'FontColor', C.dim, 'BackgroundColor', 'none', 'FontSize', 10);
    end

    % Progress bar
    uilabel(tab, 'Text', '', 'Tag', 'progress_track', ...
        'Position', [16 688 1168 6], 'BackgroundColor', [0.25 0.25 0.27]);
    uilabel(tab, 'Text', '', 'Tag', 'progress_fill', ...
        'Position', [16 688 0 6], 'BackgroundColor', C.accent);

    % Log header
    uilabel(tab, 'Text', 'Run Log', ...
        'Position', [16 670 200 18], ...
        'FontColor', C.dim, 'BackgroundColor', 'none', 'FontSize', 11);
    uibutton(tab, 'push', 'Text', 'Clear Log', ...
        'Position', [1068 666 100 24], ...
        'BackgroundColor', C.btn, 'FontColor', C.dim, 'FontSize', 10, ...
        'ButtonPushedFcn', @(~,~) log_clear(app.fig));

    % Log textarea
    app.ui.log = uitextarea(tab, ...
        'Position', [16 120 1168 542], ...
        'Editable', 'off', ...
        'BackgroundColor', [0.07 0.07 0.08], ...
        'FontColor', [0.72 0.95 0.72], ...
        'FontName', 'Courier New', ...
        'FontSize', 11, ...
        'Value', {'ThermalFEA ready.  Configure parameters and click Run.'});
    app.ui.log.Tag = 'run_log';

    % Run / Abort / Quick-open buttons
    app.ui.btn_run = uibutton(tab, 'push', 'Text', '▶  Run Pipeline', ...
        'Position', [16 66 210 46], ...
        'BackgroundColor', C.green, 'FontColor', [1 1 1], ...
        'FontSize', 14, 'FontWeight', 'bold', ...
        'ButtonPushedFcn', @(~,~) run_pipeline(app.fig));
    app.ui.btn_run.Tag = 'btn_run';

    app.ui.btn_abort = uibutton(tab, 'push', 'Text', '■  Abort', ...
        'Position', [238 66 130 46], ...
        'BackgroundColor', C.warn, 'FontColor', [1 1 1], ...
        'FontSize', 12, 'Enable', 'off', ...
        'ButtonPushedFcn', @(~,~) abort_run(app.fig));
    app.ui.btn_abort.Tag = 'btn_abort';

    uibutton(tab, 'push', 'Text', '📦  Volume Setup', ...
        'Position', [386 66 180 46], ...
        'BackgroundColor', [0.35 0.25 0.70], 'FontColor', [1 1 1], 'FontSize', 11, ...
        'ButtonPushedFcn', @(~,~) open_volume_setup(app.fig));

    uibutton(tab, 'push', 'Text', '🏷  Region Classifier', ...
        'Position', [578 66 200 46], ...
        'BackgroundColor', C.accent, 'FontColor', [1 1 1], 'FontSize', 11, ...
        'ButtonPushedFcn', @(~,~) open_classifier(app.fig));

    % Status bar
    app.ui.run_status = uilabel(tab, 'Text', 'Idle', ...
        'Position', [16 16 900 30], 'FontSize', 13, ...
        'FontColor', C.dim, 'BackgroundColor', 'none');
    app.ui.run_status.Tag = 'run_status';
end


% =========================================================================
%  TAB 6 — RESULTS
% =========================================================================
function app = build_result_tab(app, tab)
    C = colors();

    uilabel(tab, 'Text', 'Results', ...
        'Position', [16 720 300 30], ...
        'FontSize', 18, 'FontWeight', 'bold', ...
        'FontColor', C.accent, 'BackgroundColor', 'none');

    uilabel(tab, ...
        'Text', 'Open individual plot windows below.  Results are only available after a completed run.', ...
        'Position', [16 692 1100 26], ...
        'FontColor', C.dim, 'BackgroundColor', 'none', 'FontSize', 11);

    % ---- Plot cards grid ------------------------------------------------
    plots = { ...
        '🗺  Material Regions',   'material_regions', ...
            'Colour-coded volume/material assignment on the mesh surface.'; ...
        '🔲  Volumetric Mesh',    'volumetric_mesh', ...
            'Wireframe view of the full tetrahedral mesh surface.'; ...
        '🏷  Surface Regions',    'surface_regions', ...
            'BC labels painted on the mesh surface (Bartz, coolant, arc, etc.).'; ...
        '🌡  Final Temperature',  'final_temp', ...
            'Temperature distribution at the end of the simulation.'; ...
        '📈  Thermal Response',   'thermal_response', ...
            'Hottest/coldest node temperature vs time for each material region.'; ...
        '💨  Heat Flux',          'heat_flux', ...
            'Four-panel heat flux snapshots on the inner (combustion-side) surface.'; ...
    };

    ncols = 3;
    for i = 1:size(plots, 1)
        col = mod(i-1, ncols);
        row = floor((i-1) / ncols);
        bx  = 16  + col * 392;
        by  = 660 - row * 136;
        build_result_card(tab, C, plots(i,:), bx, by, app.fig);
    end

    % ---- GIF export panel -----------------------------------------------
    uilabel(tab, 'Text', '', 'Position', [16 154 1168 2], 'BackgroundColor', C.panel);
    section_label(tab, '  GIF Export', 16, 132, 300, 20, C);

    lbl(tab, 'Output folder', 16, 100, 130, 22, C);
    app.ui.gif_path = uieditfield(tab, 'text', 'Value', 'output\', ...
        'Position', [150 100 620 26], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg);
    uibutton(tab, 'push', 'Text', '📁', 'Position', [778 100 36 26], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'ButtonPushedFcn', @(~,~) browse_gif_path(app.fig));

    uibutton(tab, 'push', 'Text', '🎬  Temp GIF', ...
        'Position', [16 56 180 38], ...
        'BackgroundColor', C.accent, 'FontColor', [1 1 1], 'FontSize', 12, ...
        'ButtonPushedFcn', @(~,~) export_gif(app.fig, 'temperature'));

    uibutton(tab, 'push', 'Text', '🎬  Flux GIF', ...
        'Position', [208 56 160 38], ...
        'BackgroundColor', C.accent, 'FontColor', [1 1 1], 'FontSize', 12, ...
        'ButtonPushedFcn', @(~,~) export_gif(app.fig, 'flux'));

    uibutton(tab, 'push', 'Text', '📊  Open ALL Plots', ...
        'Position', [380 56 200 38], ...
        'BackgroundColor', C.green, 'FontColor', [1 1 1], 'FontSize', 12, ...
        'ButtonPushedFcn', @(~,~) open_plot_by_filter(app.fig, 'all'));
end

function build_result_card(tab, C, plot_info, bx, by, fig)
% by = top of card.  Card height = 120px.
    label  = plot_info{1};
    filter = plot_info{2};
    desc   = plot_info{3};

    % Card panel
    uipanel(tab, 'BackgroundColor', C.panel, ...
        'BorderType', 'none', 'Position', [bx by-120 380 120]);

    % Title button — upper ~40% of card
    uibutton(tab, 'push', 'Text', label, ...
        'Position', [bx+8 by-46 364 38], ...
        'BackgroundColor', C.btn, 'FontColor', C.fg, ...
        'FontSize', 12, 'FontWeight', 'bold', ...
        'ButtonPushedFcn', @(~,~) open_plot_by_filter(fig, filter));

    % Description — lower portion
    uilabel(tab, 'Text', desc, ...
        'Position', [bx+8 by-112 364 58], ...
        'FontSize', 10, 'FontColor', C.dim, ...
        'BackgroundColor', 'none', 'WordWrap', 'on');
end


% =========================================================================
%  PIPELINE EXECUTION
% =========================================================================
function run_pipeline(fig)
    app = fig.UserData;
    app.abort_flag = false;

    set(findobj(fig,'Tag','btn_run'),   'Enable', 'off');
    set(findobj(fig,'Tag','btn_abort'), 'Enable', 'on');

    app = apply_settings_internal(app);
    app = apply_sim_internal(app);
    fig.UserData = app;

    for i = 1:7
        lamp = findobj(fig, 'Tag', sprintf('run_lamp_%d', i));
        if ~isempty(lamp); lamp.Color = [0.35 0.35 0.35]; end
    end

    log_clear(fig);
    log_msg(fig, '══════════════════════════════════════════════════════════════');
    log_msg(fig, '  ThermalFEA Pipeline  —  %s', datestr(now));
    log_msg(fig, '══════════════════════════════════════════════════════════════');
    set_status(fig, 'Running…', [0.9 0.7 0.2]);
    update_progress(fig, 0);

    try
        mp   = app.meshparams;
        sp   = app.simparams;
        mats = app.materials;
        pdir = app.project_dir;

        % ---- Stage 1: Mesh -----------------------------------------------
        stage_start(fig, 1, 'Meshing geometry…');
        mesh_inputs = struct('step_path', mp.step_path, 'gmsh_exe', mp.gmsh_exe, ...
            'gmsh_max_vol', mp.gmsh_max_vol, 'symmetry', mp.symmetry);
        if tfea_cache('valid', pdir, 'mesh', mesh_inputs) && ~mp.reclassify && ~mp.reconfig_volumes
            log_msg(fig, '  [cache HIT] Loading mesh from cache.');
            raw = tfea_cache('load', pdir, 'mesh');
            app.mesh = raw.mesh;
        else
            out = evalc('app.mesh = gmsh_load(mp);');
            log_captured(fig, out);
        end
        if app.abort_flag; throw_abort(); end
        stage_done(fig, 1);

        % ---- Stage 2: Volume setup (interactive) -------------------------
        stage_start(fig, 2, 'Configuring volumes  [interactive window]…');
        log_msg(fig, '  Volume-setup window will open.  Configure and click Done.');
        drawnow;
        diary_file = [tempname '.txt'];
        diary(diary_file); diary on;
        app.mesh = setup_volumes(app.mesh, mats, mp);
        diary off;
        log_diary(fig, diary_file);
        fig.UserData = app;
        if app.abort_flag; throw_abort(); end
        stage_done(fig, 2);

        % ---- Stage 3: Face classification (interactive) ------------------
        stage_start(fig, 3, 'Classifying surface regions  [interactive window]…');
        log_msg(fig, '  Region-labelling window will open.  Assign BC labels and click Done.');
        drawnow;
        diary_file = [tempname '.txt'];
        diary(diary_file); diary on;
        app.mesh = mesh_classify(app.mesh, mp);
        diary off;
        log_diary(fig, diary_file);
        % Save mesh cache after classification is done
        tfea_cache('delete_downstream', pdir, 'mesh');
        tfea_cache('save', pdir, 'mesh', struct('mesh', app.mesh), mesh_inputs);
        fig.UserData = app;
        if app.abort_flag; throw_abort(); end
        stage_done(fig, 3);

        % ---- Stage 4: Assemble ------------------------------------------
        stage_start(fig, 4, 'Assembling system matrices…');
        asm_inputs = build_asm_inputs(mp, sp);
        if tfea_cache('valid', pdir, 'assembly', asm_inputs)
            log_msg(fig, '  [cache HIT] Loading assembly from cache.');
            raw = tfea_cache('load', pdir, 'assembly');
            app.asm = raw.asm;
        else
            out = evalc('[app.asm.K_cond, app.asm.M_mass, app.asm.K_conv, app.asm.f_conv] = assemble(app.mesh, mp, sp, mats);');
            log_captured(fig, out);
            tfea_cache('delete_downstream', pdir, 'assembly');
            tfea_cache('save', pdir, 'assembly', struct('asm', app.asm), asm_inputs);
        end
        if app.abort_flag; throw_abort(); end
        stage_done(fig, 4);

        % ---- Stage 5: Factorize -----------------------------------------
        stage_start(fig, 5, 'Factorizing system (iChol)…');
        fz_inputs = struct('asm_hash', tfea_cache_hash(pdir,'assembly'), ...
            'dt', sp.dt, 'ichol_droptol', sp.ichol_droptol);
        if tfea_cache('valid', pdir, 'factorize', fz_inputs)
            log_msg(fig, '  [cache HIT] Loading factorization from cache.');
            raw = tfea_cache('load', pdir, 'factorize');
            app.fz = raw.fz;
        else
            out = evalc('[app.fz.LD, app.fz.A_sys, app.fz.q_perm, app.fz.scale] = factorize(app.asm.K_cond, app.asm.M_mass, app.asm.K_conv, mp, sp);');
            log_captured(fig, out);
            tfea_cache('delete_downstream', pdir, 'factorize');
            tfea_cache('save', pdir, 'factorize', struct('fz', app.fz), fz_inputs);
        end
        if app.abort_flag; throw_abort(); end
        stage_done(fig, 5);

        % ---- Stage 6: Solve ---------------------------------------------
        stage_start(fig, 6, 'Solving transient…');
        res_inputs = struct('fz_hash', tfea_cache_hash(pdir,'factorize'), ...
            't_end', sp.t_end, 'save_every_s', sp.save_every_s);
        if tfea_cache('valid', pdir, 'results', res_inputs)
            log_msg(fig, '  [cache HIT] Loading results from cache.');
            raw = tfea_cache('load', pdir, 'results');
            app.hist = raw.hist;
            app.face = raw.face;
        else
            app.mesh.nNodes = size(app.mesh.node_m, 1);
            out = evalc('[app.hist.T, app.hist.q, app.hist.t, app.hist.T_final] = solve_transient(app.mesh, app.asm.M_mass, app.asm.K_conv, app.asm.f_conv, app.fz.LD, app.fz.A_sys, app.fz.q_perm, app.fz.scale, app.mesh.nNodes, mp, sp);');
            log_captured(fig, out);
            if app.abort_flag; throw_abort(); end
            stage_done(fig, 6);

            % ---- Stage 7: Post-process -----------------------------------
            stage_start(fig, 7, 'Post-processing…');
            out = evalc('app.face.q = normalize_flux(app.hist.q, app.mesh.surf_faces(app.mesh.inner_mask, :), app.mesh.node_m);');
            log_captured(fig, out);
            out = evalc('app.face.T = face_average_temp(app.hist.T, app.mesh.surf_faces);');
            log_captured(fig, out);

            tfea_cache('save', pdir, 'results', ...
                struct('hist', app.hist, 'face', app.face), res_inputs);
        end
        if app.abort_flag; throw_abort(); end
        stage_done(fig, 6);
        stage_done(fig, 7);

        % ---- Optional GIF -----------------------------------------------
        if sp.gif_generate
            log_msg(fig, '  Generating GIFs…');
            gif_dir = app.ui.gif_path.Value;
            if ~exist(gif_dir,'dir'); mkdir(gif_dir); end
            generate_gif(app.face.T, app.mesh.surf_faces, app.mesh.node_m, app.hist.t, ...
                'Temperature Response', 'Temperature (K)', sp.gif_length, gif_dir);
            generate_gif(app.face.q, app.mesh.surf_faces(app.mesh.inner_mask,:), ...
                app.mesh.node_m, app.hist.t, 'Flux Response', 'Heat Flux (W/m²)', ...
                sp.gif_length, gif_dir);
            log_msg(fig, '  GIFs written to %s', gif_dir);
        end

        fig.UserData = app;
        set_status(fig, sprintf('✔  Done  (%.1f s simulated)', sp.t_end), [0.3 0.9 0.4]);
        log_msg(fig, '');
        log_msg(fig, '══════════════════════════════════════════════════════════════');
        log_msg(fig, '  Pipeline complete.  Switch to the Results tab to view plots.');
        log_msg(fig, '══════════════════════════════════════════════════════════════');
        refresh_cache_status(fig);
        update_control_status(fig);

    catch ME
        if strcmp(ME.identifier, 'ThermalFEA:Aborted')
            set_status(fig, '■  Aborted by user.', [0.9 0.4 0.3]);
            log_msg(fig, '  *** Run aborted by user. ***');
        else
            set_status(fig, sprintf('✘  Error: %s', ME.message), [0.95 0.3 0.3]);
            log_msg(fig, '');
            log_msg(fig, '  *** ERROR ***');
            log_msg(fig, '  %s', ME.message);
            for i = 1:length(ME.stack)
                log_msg(fig, '    at %s  (line %d)', ME.stack(i).name, ME.stack(i).line);
            end
        end
    end

    set(findobj(fig,'Tag','btn_run'),   'Enable', 'on');
    set(findobj(fig,'Tag','btn_abort'), 'Enable', 'off');
    refresh_cache_status(fig);
end

function abort_run(fig)
    app = fig.UserData;
    app.abort_flag = true;
    fig.UserData = app;
    log_msg(fig, '  Abort requested — will stop after current stage completes.');
end

function throw_abort()
    error('ThermalFEA:Aborted', 'Run aborted by user.');
end

function inputs = build_asm_inputs(mp, sp)
% Build the struct whose hash fingerprints the assembly stage inputs.
    inputs = struct( ...
        'step_path',    mp.step_path, ...
        'symmetry',     mp.symmetry, ...
        'h_amb',        sp.h_amb, ...
        'T_amb',        sp.T_amb, ...
        'v_arc',        sp.v_arc, ...
        'I_arc',        sp.I_arc, ...
        'q_arc',        sp.q_arc, ...
        'D_t',          sp.D_t, ...
        'r_t',          sp.r_t, ...
        'p_c',          sp.p_c, ...
        'T_c',          sp.T_c, ...
        'T_gas',        sp.T_gas, ...
        'M_mol',        sp.M_mol, ...
        'gamma',        sp.gamma, ...
        'mu',           sp.mu, ...
        'Pr',           sp.Pr, ...
        'cp_g',         sp.cp_g, ...
        'T_wall_ref',   sp.T_wall_ref, ...
        'coolant_bc',   sp.coolant_bc, ...
        'mdot_coolant', sp.mdot_coolant, ...
        'T_coolant',    sp.T_coolant, ...
        'coolant_fluid',sp.coolant_fluid);
end

function h = tfea_cache_hash(project_dir, stage)
% Read the stored hash from a cache file for use as a downstream input.
    try
        fpath = fullfile(project_dir, 'cache', [stage '.mat']);
        s = load(fpath, 'cache_hash');
        h = s.cache_hash;
    catch
        h = '';
    end
end


% =========================================================================
%  INTERACTIVE STAGE LAUNCHERS
% =========================================================================
function open_classifier(fig)
    app = fig.UserData;
    if isempty(app.mesh) || ~isfield(app.mesh,'surf_faces') || isempty(app.mesh.surf_faces)
        uialert(fig, 'No mesh loaded.  Run the pipeline through Stage 1 (Mesh) first.', ...
            'No Mesh', 'Icon', 'warning');
        return;
    end
    app = apply_settings_internal(app);
    mp  = app.meshparams;
    mp.reclassify = true;

    log_msg(fig, '  Opening region classifier…');
    drawnow;
    try
        diary_file = [tempname '.txt'];
        diary(diary_file); diary on;
        app.mesh = mesh_classify(app.mesh, mp);
        diary off;
        log_diary(fig, diary_file);
        % Invalidate everything downstream of mesh
        tfea_cache('delete_downstream', app.project_dir, 'mesh');
        fig.UserData = app;
        log_msg(fig, '  Region classification updated.  Downstream caches invalidated.');
        refresh_cache_status(fig);
        update_control_status(fig);
    catch ME
        diary off;
        log_msg(fig, '  ERROR in classifier: %s', ME.message);
    end
end

function open_volume_setup(fig)
    app = fig.UserData;
    if isempty(app.mesh) || ~isfield(app.mesh,'volumes') || isempty(app.mesh.volumes)
        uialert(fig, 'No mesh loaded.  Run the pipeline through Stage 1 (Mesh) first.', ...
            'No Mesh', 'Icon', 'warning');
        return;
    end
    app  = apply_settings_internal(app);
    mp   = app.meshparams;
    mp.reconfig_volumes = true;
    mats = app.materials;

    log_msg(fig, '  Opening volume setup…');
    drawnow;
    try
        diary_file = [tempname '.txt'];
        diary(diary_file); diary on;
        app.mesh = setup_volumes(app.mesh, mats, mp);
        diary off;
        log_diary(fig, diary_file);
        tfea_cache('delete_downstream', app.project_dir, 'mesh');
        fig.UserData = app;
        log_msg(fig, '  Volume configuration updated.  Downstream caches invalidated.');
        refresh_cache_status(fig);
        update_control_status(fig);
    catch ME
        diary off;
        log_msg(fig, '  ERROR in volume setup: %s', ME.message);
    end
end


% =========================================================================
%  PLOT DISPATCHING
% =========================================================================
function open_plot_by_filter(fig, filter)
    app = fig.UserData;

    % For geometry-only plots (mesh, regions, materials) we need mesh but not hist
    geo_only = {'material_regions', 'volumetric_mesh', 'surface_regions'};

    if ~ismember(filter, geo_only) && isempty(app.hist)
        % Try loading from results cache
        if tfea_cache('valid', app.project_dir, 'results', struct())
            try
                raw = tfea_cache('load', app.project_dir, 'results');
                app.hist = raw.hist;
                app.face = raw.face;
                fig.UserData = app;
            catch
            end
        end
        if isempty(app.hist)
            uialert(fig, 'No results available.  Please run the pipeline first.', 'No Results');
            return;
        end
    end

    if ismember(filter, geo_only) && isempty(app.mesh)
        uialert(fig, 'No mesh loaded.  Run the pipeline first.', 'No Mesh');
        return;
    end

    mp   = app.meshparams;
    sp   = app.simparams;
    mats = app.materials;
    sp.gui_plot_filter = filter;

    T_face  = [];
    q_norm  = [];
    t_hist  = [];
    T_final = [];
    if ~isempty(app.hist)
        T_face  = app.face.T;
        q_norm  = app.face.q;
        t_hist  = app.hist.t;
        T_final = app.hist.T_final;
    end

    try
        plot_results(app.mesh, T_face, q_norm, t_hist, T_final, mp, sp, mats);
    catch ME
        uialert(fig, sprintf('Plot error: %s', ME.message), 'Plot Error', 'Icon', 'error');
    end
end

function export_gif(fig, mode)
    app = fig.UserData;
    if isempty(app.hist)
        uialert(fig, 'No results available.  Please run the pipeline first.', 'No Results');
        return;
    end
    gif_dir = app.ui.gif_path.Value;
    if ~exist(gif_dir, 'dir'); mkdir(gif_dir); end
    sp = app.simparams;
    switch mode
        case 'temperature'
            generate_gif(app.face.T, app.mesh.surf_faces, app.mesh.node_m, app.hist.t, ...
                'Temperature Response', 'Temperature (K)', sp.gif_length, gif_dir);
        case 'flux'
            generate_gif(app.face.q, app.mesh.surf_faces(app.mesh.inner_mask,:), ...
                app.mesh.node_m, app.hist.t, 'Flux Response', 'Heat Flux (W/m²)', ...
                sp.gif_length, gif_dir);
    end
end


% =========================================================================
%  APPLY / COLLECT UI → PARAMS
% =========================================================================
function apply_settings(fig)
    app = fig.UserData;
    app = apply_settings_internal(app);
    fig.UserData = app;
    refresh_cache_status(fig);
    update_control_status(fig);
end

function app = apply_settings_internal(app)
    ui = app.ui;
    app.project_dir                  = ui.project_dir_edit.Value;
    app.meshparams.step_path         = ui.step_path.Value;
    app.meshparams.gmsh_exe          = ui.gmsh_exe.Value;
    app.meshparams.mesh_cache        = ui.mesh_cache.Value;
    app.meshparams.assembly_cache    = ui.assembly_cache.Value;
    app.meshparams.factor_cache      = ui.factor_cache.Value;
    app.meshparams.results_cache     = ui.results_cache.Value;
    app.meshparams.gmsh_max_vol      = ui.gmsh_max_vol.Value;
    app.meshparams.region_thresh     = ui.region_thresh.Value;
    app.meshparams.symmetry = strtrim(extractBefore([ui.symmetry.Value ' '], ' '));
    % reclassify / reconfig_volumes are set to false by default; only set true
    % when explicitly triggered from the Control Panel buttons.
    app.meshparams.reclassify       = false;
    app.meshparams.reconfig_volumes = false;
end

function reset_settings(fig)
    app = fig.UserData;
    app.meshparams = default_meshparams();
    fig.UserData = app;
    sync_settings_ui(fig);
end

function sync_settings_ui(fig)
    app = fig.UserData;
    mp  = app.meshparams;
    ui  = app.ui;
    ui.project_dir_edit.Value  = app.project_dir;
    ui.step_path.Value         = char(mp.step_path);
    ui.gmsh_exe.Value          = char(mp.gmsh_exe);
    ui.mesh_cache.Value        = mp.mesh_cache;
    ui.assembly_cache.Value    = mp.assembly_cache;
    ui.factor_cache.Value      = mp.factor_cache;
    ui.results_cache.Value     = mp.results_cache;
    ui.gmsh_max_vol.Value      = mp.gmsh_max_vol;
    ui.region_thresh.Value     = mp.region_thresh;
    sym_map = struct('full','full (360°)','half','half (180° +Y)','quarter','quarter (90° +Y+Z)');
    if isfield(sym_map, mp.symmetry)
        ui.symmetry.Value = sym_map.(mp.symmetry);
    end
end

function apply_sim(fig)
    app = fig.UserData;
    app = apply_sim_internal(app);
    fig.UserData = app;
end

function reset_sim(fig)
    app = fig.UserData;
    app.simparams = default_simparams();
    fig.UserData = app;
    sync_sim_ui(fig);
end

function sync_sim_ui(fig)
    app = fig.UserData;
    sp  = app.simparams;
    ui  = app.ui;
    ui.t_end.Value         = sp.t_end;
    ui.dt.Value            = sp.dt;
    ui.solver_type.Value   = sp.type;
    ui.save_every_s.Value  = sp.save_every_s;
    ui.pcg_tol.Value       = sp.pcg_tol;
    ui.pcg_maxit.Value     = sp.pcg_maxit;
    ui.ichol_droptol.Value = sp.ichol_droptol;
    ui.D_t.Value           = sp.D_t;
    ui.r_t.Value           = sp.r_t;
    ui.p_c.Value           = sp.p_c;
    ui.T_c.Value           = sp.T_c;
    ui.T_gas.Value         = sp.T_gas;
    ui.M_mol.Value         = sp.M_mol;
    ui.gamma.Value         = sp.gamma;
    ui.mu.Value            = sp.mu;
    ui.Pr.Value            = sp.Pr;
    ui.cp_g.Value          = sp.cp_g;
    ui.T_wall_ref.Value    = sp.T_wall_ref;
    ui.h_amb.Value         = sp.h_amb;
    ui.T_amb.Value         = sp.T_amb;
    ui.v_arc.Value         = sp.v_arc;
    ui.I_arc.Value         = sp.I_arc;
    arc_area = (0.5 * sp.v_arc * sp.I_arc) / max(sp.q_arc, 1e-12);
    ui.arc_area.Value      = arc_area;
    ui.coolant_bc.Value    = sp.coolant_bc;
    ui.mdot_coolant.Value  = sp.mdot_coolant;
    ui.T_coolant.Value     = sp.T_coolant;
    ui.coolant_fluid.Value = sp.coolant_fluid;
    ui.gif_generate.Value  = sp.gif_generate;
    ui.gif_length.Value    = sp.gif_length;
end

function app = apply_sim_internal(app)
    ui = app.ui;
    sp = app.simparams;
    sp.t_end         = ui.t_end.Value;
    sp.dt            = ui.dt.Value;
    sp.type          = ui.solver_type.Value;
    sp.save_every_s  = ui.save_every_s.Value;
    sp.pcg_tol       = ui.pcg_tol.Value;
    sp.pcg_maxit     = ui.pcg_maxit.Value;
    sp.ichol_droptol = ui.ichol_droptol.Value;
    sp.D_t           = ui.D_t.Value;
    sp.r_t           = ui.r_t.Value;
    sp.p_c           = ui.p_c.Value;
    sp.T_c           = ui.T_c.Value;
    sp.T_gas         = ui.T_gas.Value;
    sp.M_mol         = ui.M_mol.Value;
    sp.gamma         = ui.gamma.Value;
    sp.mu            = ui.mu.Value;
    sp.Pr            = ui.Pr.Value;
    sp.cp_g          = ui.cp_g.Value;
    sp.T_wall_ref    = ui.T_wall_ref.Value;
    sp.h_amb         = ui.h_amb.Value;
    sp.T_amb         = ui.T_amb.Value;
    sp.v_arc         = ui.v_arc.Value;
    sp.I_arc         = ui.I_arc.Value;
    arc_area         = ui.arc_area.Value;
    sp.q_arc         = (0.5 * sp.v_arc * sp.I_arc) / max(arc_area, 1e-12);
    sp.coolant_bc    = ui.coolant_bc.Value;
    sp.mdot_coolant  = ui.mdot_coolant.Value;
    sp.T_coolant     = ui.T_coolant.Value;
    sp.coolant_fluid = ui.coolant_fluid.Value;
    sp.gif_generate  = ui.gif_generate.Value;
    sp.gif_length    = ui.gif_length.Value;
    sp.gif_path      = app.ui.gif_path.Value;
    app.simparams    = sp;
end


% =========================================================================
%  CACHE MANAGEMENT (UI callbacks)
% =========================================================================
function refresh_cache_status(fig)
    app = fig.UserData;
    if isempty(app.project_dir); return; end

    info = tfea_cache('info', app.project_dir);
    stages = {'mesh', 'assembly', 'factorize', 'results'};

    for i = 1:length(stages)
        s    = stages{i};
        si   = info.(s);
        lamp = findobj(fig, 'Tag', ['cache_lamp_' s]);
        slbl = findobj(fig, 'Tag', ['cache_status_' s]);
        szlb = findobj(fig, 'Tag', ['cache_size_' s]);

        if isempty(lamp); continue; end

        if si.exists
            lamp.Color = [0.2 0.85 0.4];
            slbl.Text  = sprintf('Present  (%s)', si.date);
            szlb.Text  = sprintf('%.1f MB  |  %s', si.size_mb, si.path);
        else
            lamp.Color = [0.5 0.5 0.5];
            slbl.Text  = 'Not present';
            szlb.Text  = '';
        end

        % Hash lamp: grey until we attempt a check
        lamp_h = findobj(fig, 'Tag', ['cache_lamp_hash_' s]);
        if ~isempty(lamp_h)
            lamp_h.Color = [0.45 0.45 0.45];
        end
    end
end

function update_control_status(fig)
% Update per-stage lamps and status labels in the Control tab.
    app = fig.UserData;
    if isempty(app.project_dir); return; end

    info = tfea_cache('info', app.project_dir);

    stage_map = { ...
        'mesh',      'mesh'; ...
        'assembly',  'assembly'; ...
        'factorize', 'factorize'; ...
        'results',   'results'; ...
    };

    % Map cache stages to control card tags
    ctrl_map = {'mesh','mesh'; 'volumes','mesh'; 'classify','mesh'; ...
                'assembly','assembly'; 'factorize','factorize'};

    for i = 1:size(ctrl_map, 1)
        ctrl_tag   = ctrl_map{i,1};
        cache_key  = ctrl_map{i,2};

        lamp = findobj(fig, 'Tag', ['ctrl_lamp_' ctrl_tag]);
        slbl = findobj(fig, 'Tag', ['ctrl_status_' ctrl_tag]);
        if isempty(lamp); continue; end

        si = info.(cache_key);
        if si.exists
            lamp.Color = [0.2 0.85 0.4];
            slbl.Text  = 'Cached';
        else
            lamp.Color = [0.5 0.5 0.5];
            slbl.Text  = 'Not run';
        end
    end

    % Project label
    plbl = findobj(fig, 'Tag', 'ctrl_project_lbl');
    if ~isempty(plbl)
        if ~isempty(app.project_file)
            plbl.Text = app.project_file;
        elseif ~isempty(app.project_dir)
            plbl.Text = app.project_dir;
        end
    end
end

function invalidate_cache(src)
    tag   = src.Tag;
    stage = extractAfter(tag, 'btn_invalidate_');
    fig   = ancestor(src, 'figure');
    app   = fig.UserData;
    tfea_cache('delete', app.project_dir, stage);
    log_msg(fig, '  Cache deleted: %s', stage);
    refresh_cache_status(fig);
    update_control_status(fig);
end

function invalidate_cache_downstream(src)
    tag   = src.Tag;
    stage = extractAfter(tag, 'btn_invalidate_down_');
    fig   = ancestor(src, 'figure');
    app   = fig.UserData;
    tfea_cache('delete_downstream', app.project_dir, stage);
    log_msg(fig, '  Downstream caches deleted from: %s', stage);
    refresh_cache_status(fig);
    update_control_status(fig);
end

function show_cache_path(src)
    tag   = src.Tag;
    stage = extractAfter(tag, 'btn_path_');
    fig   = ancestor(src, 'figure');
    app   = fig.UserData;
    fpath = fullfile(app.project_dir, 'cache', [stage '.mat']);
    uialert(fig, sprintf('Cache path:\n%s', fpath), stage, 'Icon', 'info');
end

function clear_all_caches(fig)
    app = fig.UserData;
    tfea_cache('delete_all', app.project_dir);
    log_msg(fig, '  All cache files cleared.');
    refresh_cache_status(fig);
    update_control_status(fig);
end


% =========================================================================
%  PROJECT SAVE / LOAD
% =========================================================================
function save_project_cb(fig)
    app = fig.UserData;
    if isempty(app.project_file)
        save_project_as_cb(fig);
        return;
    end
    save_project(fig, app.project_file);
end

function save_project_as_cb(fig)
    [f, d] = uiputfile('*.tfea', 'Save project as…', 'my_project.tfea');
    restore_gui_dir();
    if isequal(f, 0); return; end
    save_project(fig, fullfile(d, f));
end

function save_project(fig, path)
    app = fig.UserData;
    app = apply_settings_internal(app);
    app = apply_sim_internal(app);
    meshparams   = app.meshparams;   %#ok<NASGU>
    simparams    = app.simparams;    %#ok<NASGU>
    project_path = path;             %#ok<NASGU>
    project_dir  = app.project_dir;  %#ok<NASGU>
    save(path, 'meshparams', 'simparams', 'project_path', 'project_dir');
    app.project_file = path;
    fig.UserData = app;
    try; save('last_project.tfea', 'meshparams', 'simparams', 'project_path', 'project_dir'); catch; end
    log_msg(fig, '  Project saved: %s', path);
    update_control_status(fig);
end

function load_project(fig, path)
    s = load(path, '-mat');
    app = fig.UserData;

    if isfield(s, 'project_dir') && ~isempty(s.project_dir)
        app.project_dir = s.project_dir;
    end
    if isfield(s, 'meshparams')
        app.meshparams = s.meshparams;
        % Ensure new fields exist
        if ~isfield(app.meshparams, 'results_cache')
            app.meshparams.results_cache = fullfile(app.project_dir, 'cache', 'results.mat');
        end
    end
    if isfield(s, 'simparams')
        app.simparams = s.simparams;
    end

    app.project_file = path;
    fig.UserData = app;

    sync_settings_ui(fig);
    sync_sim_ui(fig);
    refresh_cache_status(fig);
    update_control_status(fig);
    log_msg(fig, '  Project loaded: %s', path);
end


% =========================================================================
%  CLOSE / SESSION
% =========================================================================
function onClose(fig, ~)
    % save_project internally writes last_project.tfea as a side effect.
    % Guarded because the figure may still be on the splash screen (no
    % project open yet), in which case UserData won't carry project fields.
    try
        app = fig.UserData;
        if isstruct(app) && isfield(app, 'project_file') && isfield(app, 'project_dir')
            if ~isempty(app.project_file)
                save_project(fig, app.project_file);
            elseif ~isempty(app.project_dir)
                save_project(fig, fullfile(app.project_dir, 'last_project.tfea'));
            end
        end
    catch
    end
    delete(fig);
end


% =========================================================================
%  FILE BROWSER HELPERS
% =========================================================================
function browse_step(fig)
    [f, d] = uigetfile({'*.step;*.stp','STEP files';'*.*','All files'}, 'Select STEP file');
    restore_gui_dir();
    if isequal(f, 0); return; end
    app = fig.UserData;
    app.ui.step_path.Value = fullfile(d, f);
    fig.UserData = app;
end

function browse_gmsh(fig)
    [f, d] = uigetfile({'gmsh.exe;gmsh','Gmsh executable';'*.*','All'}, 'Select Gmsh executable');
    restore_gui_dir();
    if isequal(f, 0); return; end
    app = fig.UserData;
    app.ui.gmsh_exe.Value = fullfile(d, f);
    fig.UserData = app;
end

function browse_project_dir(fig)
    d = uigetdir(pwd, 'Select project folder');
    restore_gui_dir();
    if isequal(d, 0); return; end
    app = fig.UserData;
    app.project_dir = d;
    app.ui.project_dir_edit.Value = d;
    % Update cache paths to new dir
    app.meshparams.mesh_cache      = fullfile(d, 'cache', 'mesh.mat');
    app.meshparams.assembly_cache  = fullfile(d, 'cache', 'assembly.mat');
    app.meshparams.factor_cache    = fullfile(d, 'cache', 'factorize.mat');
    app.meshparams.results_cache   = fullfile(d, 'cache', 'results.mat');
    sync_settings_ui(fig);
    fig.UserData = app;
    refresh_cache_status(fig);
end

function browse_gif_path(fig)
    d = uigetdir('output', 'Select GIF output folder');
    restore_gui_dir();
    if isequal(d, 0); return; end
    app = fig.UserData;
    app.ui.gif_path.Value = [d filesep];
    fig.UserData = app;
end


% =========================================================================
%  RUN LOG, STAGE LAMPS, STDOUT CAPTURE
% =========================================================================
function log_msg(fig, fmt, varargin)
    logbox = findobj(fig, 'Tag', 'run_log');
    if isempty(logbox); return; end
    if nargin > 1
        line = sprintf(fmt, varargin{:});
    else
        line = fmt;
    end
    ts      = datestr(now, 'HH:MM:SS');
    new_line = sprintf('[%s]  %s', ts, line);
    v = logbox.Value;
    if isequal(v, {' '}) || isempty(v) || isequal(v, {'ThermalFEA ready.  Configure parameters and click Run.'})
        logbox.Value = {new_line};
    else
        if ischar(v); v = {v}; end
        logbox.Value = [v; {new_line}];
    end
    scroll(logbox, 'bottom');
    drawnow limitrate;
end

function log_captured(fig, txt)
    if isempty(txt); return; end
    txt = regexprep(txt, '<[^>]*>', '');
    txt = regexprep(txt, '(\n\s*){3,}', '\n\n');
    lines = strsplit(txt, newline);
    logbox = findobj(fig, 'Tag', 'run_log');
    if isempty(logbox); return; end
    new_lines = {};
    ts = datestr(now, 'HH:MM:SS');
    for i = 1:numel(lines)
        ln = strtrim(lines{i});
        if isempty(ln); continue; end
        new_lines{end+1} = sprintf('[%s]  %s', ts, ln); %#ok<AGROW>
    end
    if isempty(new_lines); return; end
    v = logbox.Value;
    if isequal(v, {' '}) || isempty(v) || isequal(v, {'ThermalFEA ready.  Configure parameters and click Run.'})
        logbox.Value = new_lines(:);
    else
        if ischar(v); v = {v}; end
        logbox.Value = [v; new_lines(:)];
    end
    scroll(logbox, 'bottom');
    drawnow limitrate;
end

function log_diary(fig, diary_file)
    try
        if ~exist(diary_file, 'file'); return; end
        txt = fileread(diary_file);
        delete(diary_file);
        log_captured(fig, txt);
    catch
    end
end

function log_clear(fig)
    logbox = findobj(fig, 'Tag', 'run_log');
    if ~isempty(logbox); logbox.Value = {' '}; end
end

function stage_start(fig, idx, msg)
    lamp = findobj(fig, 'Tag', sprintf('run_lamp_%d', idx));
    if ~isempty(lamp); lamp.Color = [0.95 0.75 0.1]; end
    set_status(fig, msg, [0.95 0.75 0.1]);
    log_msg(fig, '  ▶ Stage %d: %s', idx, msg);
    update_progress(fig, (idx-1)/7);
    drawnow;
end

function stage_done(fig, idx)
    lamp = findobj(fig, 'Tag', sprintf('run_lamp_%d', idx));
    if ~isempty(lamp); lamp.Color = [0.2 0.85 0.4]; end
    update_progress(fig, idx/7);
    drawnow;
end

function update_progress(fig, frac)
    fill = findobj(fig, 'Tag', 'progress_fill');
    if ~isempty(fill)
        fill.Position(3) = max(0, round(frac * 1168));
    end
end

function set_status(fig, msg, col)
    slbl = findobj(fig, 'Tag', 'run_status');
    if ~isempty(slbl)
        slbl.Text      = msg;
        slbl.FontColor = col;
    end
end


% =========================================================================
%  DEFAULTS
% =========================================================================
function mp = default_meshparams()
    mp.step_path        = '';
    mp.gmsh_exe         = 'resources\gmsh.exe';
    mp.mesh_cache       = 'cache\mesh.mat';
    mp.assembly_cache   = 'cache\assembly.mat';
    mp.factor_cache     = 'cache\factorize.mat';
    mp.results_cache    = 'cache\results.mat';
    mp.gmsh_max_vol     = 0.1;
    mp.region_thresh    = 30;
    mp.reclassify       = false;
    mp.reconfig_volumes = false;
    mp.symmetry         = 'quarter';
end

function sp = default_simparams()
    sp.t_end         = 180;
    sp.dt            = 1.0;
    sp.type          = 'transient';
    sp.save_every_s  = 1.0;
    sp.pcg_tol       = 1e-4;
    sp.pcg_maxit     = 50;
    sp.ichol_droptol = 1e-4;
    sp.D_t           = (0.3 * 25.4)/1000;
    sp.r_t           = (0.343 * 25.4)/1000;
    sp.p_c           = 3.8e5;
    sp.T_c           = 4105;
    sp.T_gas         = 4105;
    sp.M_mol         = 0.022;
    sp.gamma         = 1.2;
    sp.mu            = 8e-5;
    sp.Pr            = 0.5;
    sp.cp_g          = 3247.7;
    sp.T_wall_ref    = 300;
    sp.h_amb         = 10;
    sp.T_amb         = 293;
    sp.v_arc         = 165;
    sp.I_arc         = 200;
    sp.q_arc         = (0.5 * 165 * 200) / 0.0007870952;
    sp.coolant_bc    = 'robin';
    sp.mdot_coolant  = 2;
    sp.T_coolant     = 300;
    sp.coolant_fluid = 5;
    sp.gif_generate  = false;
    sp.gif_path      = 'output\';
    sp.gif_length    = 15;
end

function materials = load_materials()
    materials = struct('name',{}, 'k',{}, 'rho',{}, 'cp',{}, 'isFluid',{}, 'mu',{}, 'Pr',{});
    mat_dir = dir('resources\*.mat');
    if isempty(mat_dir)
        mat_dir = dir('resources/*.mat');
    end
    for m = 1:length(mat_dir)
        try
            path = fullfile(mat_dir(m).folder, mat_dir(m).name);
            tmp  = load(path);
            fn   = fieldnames(tmp);
            materials(m) = tmp.(fn{1});
        catch
        end
    end
end


% =========================================================================
%  UI WIDGET HELPERS
% =========================================================================
function C = colors()
    C.bg     = [0.12 0.12 0.14];
    C.panel  = [0.17 0.17 0.19];
    C.fg     = [0.90 0.90 0.92];
    C.dim    = [0.55 0.55 0.60];
    C.edit   = [0.18 0.18 0.20];
    C.btn    = [0.22 0.22 0.26];
    C.accent = [0.25 0.55 0.95];
    C.green  = [0.18 0.68 0.38];
    C.warn   = [0.80 0.28 0.18];
end

function h = labeled_edit(parent, label_text, x, y, w, default_val, C)
    uilabel(parent, 'Text', label_text, ...
        'Position', [x y+30 w 18], ...
        'FontSize', 10, 'FontColor', C.dim, 'BackgroundColor', 'none');
    h = uieditfield(parent, 'text', ...
        'Value', char(default_val), ...
        'Position', [x y w 28], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg);
end

function h = num_edit(parent, default_val, x, y, w, C)
    h = uieditfield(parent, 'numeric', ...
        'Value', double(default_val), ...
        'Position', [x y w 26], ...
        'BackgroundColor', C.edit, 'FontColor', C.fg);
end

function lbl(parent, txt, x, y, w, h, C)
    uilabel(parent, 'Text', txt, ...
        'Position', [x y w h], ...
        'FontColor', C.fg, 'BackgroundColor', 'none', 'FontSize', 11);
end

function section_label(parent, txt, x, y, w, h, C)
    uilabel(parent, 'Text', txt, ...
        'Position', [x y w h], ...
        'FontSize', 13, 'FontWeight', 'bold', ...
        'FontColor', C.accent, 'BackgroundColor', 'none');
end
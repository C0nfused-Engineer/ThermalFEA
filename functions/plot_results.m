function plot_results(mesh, T_face, q_norm, t_hist, T_final, meshparams, simparams, materials)
% PLOT_RESULTS  Generate thermal FEA visualisation figures.
%
%   If simparams.gui_plot_filter is set, only that figure is opened:
%     'material_regions' | 'volumetric_mesh' | 'surface_regions'
%     'final_temp'       | 'thermal_response' | 'heat_flux' | 'all'
%   If the field is absent or 'all', every figure is generated.

    % ---- Filter dispatch ------------------------------------------------
    filter = 'all';
    if isfield(simparams, 'gui_plot_filter') && ~isempty(simparams.gui_plot_filter)
        filter = simparams.gui_plot_filter;
    end

    do_geo = ismember(filter, {'all','material_regions','volumetric_mesh','surface_regions'});
    do_mat = ismember(filter, {'all','material_regions'});
    do_vol = ismember(filter, {'all','volumetric_mesh'});
    do_srf = ismember(filter, {'all','surface_regions'});
    do_tmp = ismember(filter, {'all','final_temp'});
    do_trp = ismember(filter, {'all','thermal_response'});
    do_flx = ismember(filter, {'all','heat_flux'});

    % For result-dependent plots, guard against empty inputs
    has_results = ~isempty(T_face) && ~isempty(q_norm) && ~isempty(t_hist) && ~isempty(T_final);
    if (do_tmp || do_trp || do_flx) && ~has_results
        warning('plot_results: no simulation results available for this plot type.');
        do_tmp = false; do_trp = false; do_flx = false;
    end

    node    = mesh.node;
    node_m  = mesh.node_m;
    elem_mat = mesh.elem_mat;
    f2t      = mesh.f2t;
    surf_faces  = mesh.surf_faces;
    inner_mask  = mesh.inner_mask;
    outer_mask  = mesh.outer_mask;
    nVol        = length(mesh.volumes);

    % Shared colour table (used by material regions AND thermal response)
    mat_colors = [0.80 0.40 0.10;
                  0.88 0.90 0.92;
                  0.80 0.65 0.20;
                  0.20 0.60 0.40;
                  0.70 0.20 0.20;
                  0.20 0.40 0.80];
    face_vol = mesh.elem_vol(f2t);   % surface face -> volume ID

    %% Material Regions
    if do_mat
    fig_mat = figure('Name', 'Material Regions');
    ax_mat  = axes(fig_mat);
    hold(ax_mat, 'on');
    mat_leg_handles = gobjects(nVol, 1);
    for v = 1:nVol
        v_id      = mesh.volumes(v).id;
        mat_faces = surf_faces(face_vol == v_id, :);
        col       = mat_colors(mod(v-1, size(mat_colors,1)) + 1, :);
        mat_leg_handles(v) = trisurf(mat_faces, node(:,1), node(:,2), node(:,3), ...
            'FaceColor', col, 'EdgeColor', [0.15 0.15 0.15], 'EdgeAlpha', 0.25, ...
            'FaceAlpha', 1, 'Parent', ax_mat);
    end
    title(ax_mat, 'Material Regions'); axis(ax_mat, 'equal'); view(ax_mat, [0 0]);
    xlabel(ax_mat, 'X (mm)'); ylabel(ax_mat, 'Y (mm)'); zlabel(ax_mat, 'Z (mm)');
    legend(ax_mat, mat_leg_handles, ...
        arrayfun(@(v) sprintf('Vol %d — %s', mesh.volumes(v).id, materials(mesh.volumes(v).material).name), ...
        1:nVol, 'UniformOutput', false), 'Location', 'best');
    draw_coolant_channels(meshparams, node_m, 'mm');
    style_dark(ax_mat);
    end % do_mat

    %% Volumetric mesh
    if do_vol
    figure('Name', 'Volumetric Mesh');
    trisurf(surf_faces, node(:,1), node(:,2), node(:,3), ...
        'EdgeColor', [0.15 0.15 0.15], 'FaceColor', [0.8 0.8 0.8]);
    xlabel('X (mm)'); ylabel('Y (mm)'); zlabel('Z (mm)');
    axis equal; view([0 0]); title('Volumetric Mesh');
    end % do_vol

    %% Surface Regions
    if do_srf
    figure('Name', 'Surface Regions');
    hold on;
    LABEL_COLORS = struct( ...
        'insulated', [0.35 0.45 0.75], ...
        'bartz',     [0.85 0.20 0.20], ...
        'coolant',   [0.90 0.55 0.10], ...
        'ambient',   [0.20 0.70 0.40], ...
        'arc',       [0.75 0.20 0.90]);
    nRegions = length(mesh.regions);
    legend_entries = {};
    legend_handles = [];
    for r = 1:nRegions
        fidx = mesh.regions(r).face_idx;
        fv   = surf_faces(fidx, :);
        col  = LABEL_COLORS.(mesh.regions(r).label);
        ph   = trisurf(fv, node(:,1), node(:,2), node(:,3), ...
            'FaceColor', col, 'EdgeColor', 'none', 'FaceAlpha', 1.0);
        lbl = mesh.regions(r).label;
        if ~any(strcmp(legend_entries, lbl))
            legend_entries{end+1} = lbl;  %#ok<AGROW>
            legend_handles(end+1) = ph;   %#ok<AGROW>
        end
    end
    title(sprintf('Surface Regions  (%d total)', nRegions));
    xlabel('X (mm)'); ylabel('Y (mm)'); zlabel('Z (mm)');
    axis equal; view([0 0]);
    legend(legend_handles, legend_entries, 'Location', 'best');
    style_dark(gca);
    end % do_srf

    %% Final temperature distribution
    if do_tmp
    figure('Name', 'Final Temperature');
    trisurf(surf_faces, node_m(:,1), node_m(:,2), node_m(:,3), T_final, ...
        'EdgeColor', 'none', 'FaceAlpha', 1.0, 'FaceColor', 'interp');
    colormap('hot'); cb = colorbar;
    title(sprintf('Temperature at t = %.0f s (K)', simparams.t_end));
    xlabel('X (m)'); ylabel('Y (m)'); zlabel('Z (m)');
    cb.Label.String = 'Temperature (K)';
    axis equal; view([0 0]);
    hold on;
    draw_coolant_channels(meshparams, node_m, 'm');
    style_dark(gca);
    ax = gca;
    z = zoom;
    setAxes3DPanAndZoomStyle(z, ax, 'camera')
    end % do_tmp

    %% Thermal response curves
    if do_trp
    figure('Name', 'Thermal Response');
    ax_tr = gca;
    hold(ax_tr, 'on');

    leg_str = {};
    leg_h   = [];

    % Per-volume hottest (solid) and coldest (dotted), coloured by mat_colors
    for v = 1:nVol
        v_id       = mesh.volumes(v).id;
        vol_fmask  = (face_vol == v_id);
        if ~any(vol_fmask); continue; end

        T_vol = T_face(vol_fmask, :);
        [~, iHot]  = max(T_vol(:, end));
        [~, iCold] = min(T_vol(:, end));

        col      = mat_colors(mod(v-1, size(mat_colors,1)) + 1, :);
        mat_name = materials(mesh.volumes(v).material).name;

        lh = plot(ax_tr, t_hist, T_vol(iHot, :),  '-',  'Color', col, 'LineWidth', 1.8);
        leg_h(end+1) = lh; leg_str{end+1} = sprintf('Vol %d %s — hot', v_id, mat_name); %#ok<AGROW>
        lh = plot(ax_tr, t_hist, T_vol(iCold, :), ':',  'Color', col, 'LineWidth', 1.8);
        leg_h(end+1) = lh; leg_str{end+1} = sprintf('Vol %d %s — cold', v_id, mat_name); %#ok<AGROW>
    end

    %% --- Material reference lines ---
    % Melting points (K): steel ~1700 K, copper ~1358 K
    % Half-melting (50% homologous — creep/softening onset): steel ~850 K, copper ~679 K
    T_melt_steel  = 1700;   % K
    T_melt_copper = 1358;   % K
    T_soft_steel  = T_melt_steel  * 0.5;   % 850 K
    T_soft_copper = T_melt_copper * 0.5;   % 679 K

    xl = xlim(ax_tr);
    if xl(1) == 0 && xl(2) == 0; xl = [t_hist(1), t_hist(end)]; end

    % Reference lines — labelled directly on the plot, not in the legend.
    % Red   = melt temperature.  Green = 0.5× melt (creep/softening onset).
    red   = [1.00 0.20 0.20];
    green = [0.20 0.85 0.20];
    x_lbl = xl(2);   % right edge of the time axis

    plot(ax_tr, xl, [T_melt_steel  T_melt_steel],  '-', 'Color', red,   'LineWidth', 1.2, 'HandleVisibility', 'off');
    plot(ax_tr, xl, [T_melt_copper T_melt_copper], '-', 'Color', red,   'LineWidth', 1.2, 'HandleVisibility', 'off');
    plot(ax_tr, xl, [T_soft_steel  T_soft_steel],  '-', 'Color', green, 'LineWidth', 1.2, 'HandleVisibility', 'off');
    plot(ax_tr, xl, [T_soft_copper T_soft_copper], '-', 'Color', green, 'LineWidth', 1.2, 'HandleVisibility', 'off');

    text(ax_tr, x_lbl, T_melt_steel,  sprintf(' Steel melt (%.0f K)',       T_melt_steel),  'Color', red,   'FontSize', 8, 'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'right');
    text(ax_tr, x_lbl, T_melt_copper, sprintf(' Copper melt (%.0f K)',      T_melt_copper), 'Color', red,   'FontSize', 8, 'VerticalAlignment', 'top',    'HorizontalAlignment', 'right');
    text(ax_tr, x_lbl, T_soft_steel,  sprintf(' Steel 0.5× melt (%.0f K)', T_soft_steel),  'Color', green, 'FontSize', 8, 'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'right');
    text(ax_tr, x_lbl, T_soft_copper, sprintf(' Copper 0.5× melt (%.0f K)',T_soft_copper), 'Color', green, 'FontSize', 8, 'VerticalAlignment', 'top',    'HorizontalAlignment', 'right');

    legend(ax_tr, leg_h, leg_str, 'Location', 'southeast', 'FontSize', 8);
    xlabel(ax_tr, 'Time (s)'); ylabel(ax_tr, 'Temperature (K)');
    title(ax_tr, 'Thermal Response'); grid(ax_tr, 'on');
    style_dark(ax_tr);
    end % do_trp

    %% Heat Flux Snapshots
    if do_flx
    nSnaps   = 4;
    snap_idx = round(linspace(1, size(q_norm,2), nSnaps));
    inner_faces = surf_faces(inner_mask,:);

    q_face = (q_norm(inner_faces(:,1),:) + ...
              q_norm(inner_faces(:,2),:) + ...
              q_norm(inner_faces(:,3),:)) / 3;

    q_min = min(q_face(:,2:end), [], 'all');
    q_max = max(q_face(:,2:end), [], 'all');

    figure('Name', 'Heat Flux Snapshots');
    for i = 1:nSnaps
        subplot(2, 2, i);
        trisurf(inner_faces, node_m(:,1), node_m(:,2), node_m(:,3), ...
            'FaceVertexCData', q_face(:,snap_idx(i)), ...
            'FaceColor', 'flat', 'EdgeColor', [0.15 0.15 0.15], 'EdgeAlpha', 0.25);
        colormap('hot'); clim([q_min, q_max]);
        axis equal; view([0 0]);

        hold on;
        draw_coolant_channels(meshparams, node_m, 'm');

        title(sprintf('t = %.1f s', t_hist(snap_idx(i))));
        xlabel('X (m)'); ylabel('Z (m)');

        style_dark(gca);
    end

    cb = colorbar('Position', [0.93 0.1 0.02 0.8]);
    cb.Label.String = 'Heat Flux (W/m²)';
    cb.Color = 'w';
    set(gcf, 'Color', 'k');
    set(gcf, 'Position', [100 100 1200 900]);
    end % do_flx

    function draw_coolant_channels(meshparams, node_m_or_node, units)
        sym = mesh.symmetry;

        for v = 1:length(mesh.volumes)
            vol = mesh.volumes(v);
            if ~vol.coolant; continue; end

            nChannels = length(vol.x_c);
            theta     = linspace(0, 2*pi, 64);

            for c = 1:nChannels
                x_c = vol.x_c(c);
                R_c = vol.R_c(c);
                D_c = vol.D_c(c);
                r   = D_c / 2;

                if strcmp(units, 'm')
                    x_c = x_c / 1000;
                    R_c = R_c / 1000;
                    r   = r   / 1000;
                end

                cx = x_c + r * cos(theta);
                cz = R_c + r * sin(theta);

                plot3(cx, zeros(size(theta)), cz, 'c-', 'LineWidth', 1.5, 'HandleVisibility', 'off');

                if ~strcmp(sym, 'quarter')
                    plot3(cx, zeros(size(theta)), -cz, 'c-', 'LineWidth', 1.5, 'HandleVisibility', 'off');
                end
            end
        end
    end

    function style_dark(ax)
        ax.Color          = 'k';
        ax.XColor         = 'w';
        ax.YColor         = 'w';
        ax.ZColor         = 'w';
        ax.GridColor      = [0.3 0.3 0.3];
        grid(ax, 'on');
        ax.GridAlpha      = 0.8;
        ax.Title.Color    = 'w';
        ax.XLabel.Color   = 'w';
        ax.YLabel.Color   = 'w';
        ax.ZLabel.Color   = 'w';
        fig = ax.Parent;
        fig.Color = 'k';
        leg = findobj(fig, 'Type', 'Legend');
        if ~isempty(leg)
            leg.Color     = 'k';
            leg.TextColor = 'w';
            leg.EdgeColor = 'w';
        end
        cb = findobj(fig, 'Type', 'ColorBar');
        if ~isempty(cb)
            cb.Color = 'w';
        end
    end
end
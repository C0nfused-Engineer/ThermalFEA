function generate_gif(face_data, surf_faces, node_m, t_hist, title_str, label_str, gif_duration, output_path)

    nSnaps  = size(face_data, 2);
    fps     = nSnaps / gif_duration;
    delay   = 1 / fps;

    fprintf('Generating GIF: %d frames at %.2f fps (%.1f s duration)\n', nSnaps, fps, gif_duration);

    if ~exist(output_path, 'dir')
        mkdir(output_path);
    end

    % NOTE: '+' on two char arrays does element-wise ASCII addition, not
    % concatenation -- that's a `string`-class-only behavior. title_str
    % here is a plain char literal (e.g. 'Temperature Response'), so the
    % old `title_str + '.gif'` threw "Matrix dimensions must agree" on
    % every call. char(title_str) also guards against a `string`-typed
    % caller so this works either way.
    gif_path = fullfile(output_path, [char(title_str) '.gif']);
    fprintf('Saving to: %s\n', gif_path);

    % omitnan: normalize_flux.m marks nodes off the heated surface as NaN
    % (rather than a bogus huge value) so they never skew this range.
    v_min = min(face_data(:), [], 'omitnan');
    v_max = max(face_data(:), [], 'omitnan');

    % clim() requires v_min < v_max strictly.  Guard against the two ways
    % that can fail: an entirely-NaN field (omitnan on all-NaN returns
    % NaN, and NaN < NaN is false), or a genuinely uniform/flat field
    % (e.g. a single-snapshot export at initial condition, where every
    % node is exactly T_init).  Either would otherwise crash clim() with
    % "Limits must be a 2-element vector of increasing numeric values."
    if isnan(v_min) || isnan(v_max)
        warning('generate_gif: %s is entirely NaN — using a placeholder [0,1] color range. Check that app.hist has valid data before exporting.', title_str);
        v_min = 0; v_max = 1;
    elseif v_min == v_max
        warning('generate_gif: %s is uniform (%.4g) across all nodes/snapshots — padding color range so clim() doesn''t error. Check whether only one snapshot is present (app.hist.t) or the field is genuinely flat.', title_str, v_min);
        pad   = max(abs(v_min) * 0.01, 1e-6);
        v_min = v_min - pad;
        v_max = v_max + pad;
    end

    fig = figure('Name', title_str, 'Color', 'k', ...
        'Units', 'pixels', 'Position', [50 50 1600 900]);
    ax = axes(fig);

    for i = 1:nSnaps
        cla(ax);

        trisurf(surf_faces, node_m(:,1), node_m(:,2), node_m(:,3), ...
            'FaceVertexCData', face_data(:, i), ...
            'FaceColor', 'flat', 'EdgeColor', [0.15 0.15 0.15], 'EdgeAlpha', 0.01, ...
            'Parent', ax);

        colormap(ax, 'hot');
        clim(ax, [v_min, v_max]);

        cb              = colorbar(ax);
        cb.Label.String = label_str;
        cb.Color        = 'w';

        title(ax, sprintf('%s — t = %.2f s', title_str, t_hist(i)), 'Color', 'w');
        xlabel(ax, 'X (m)'); ylabel(ax, 'Y (m)'); zlabel(ax, 'Z (m)');
        ax.Color  = 'k';
        ax.XColor = 'w';
        ax.YColor = 'w';
        ax.ZColor = 'w';

        axis(ax, 'equal');
        view(ax, [0 0]);

        drawnow;
        pause(0.05);   % small pause lets the renderer finish before capture

        frame    = getframe(fig);
        img      = frame2im(frame);
        [A, map] = rgb2ind(img, 256);

        if i == 1
            imwrite(A, map, gif_path, 'gif', 'LoopCount', Inf, 'DelayTime', delay);
        else
            imwrite(A, map, gif_path, 'gif', 'WriteMode', 'append', 'DelayTime', delay);
        end

        if mod(i, max(1, floor(nSnaps/10))) == 0
            fprintf('  GIF: %d%%\n', round(100*i/nSnaps));
        end
    end

    fprintf('GIF saved to %s\n', gif_path);
    close(fig);
end
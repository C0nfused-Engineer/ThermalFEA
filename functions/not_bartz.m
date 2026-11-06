function h_g = not_bartz(centroids, simparams)
% BARTZ  Compute local convective heat transfer coefficient using the Bartz
%        equation with area-ratio correction derived from the mesh geometry.
%
%   h_g = bartz(centroids, simparams)
%
%   centroids  - Nx3 matrix of inner face centroid coordinates (m)
%                X is axial, Y and Z are radial
%   simparams  - Struct with fields:
%     .D_t     - Throat diameter (m)
%     .r_t     - Throat radius of curvature (m)
%     .p_c     - Chamber pressure (Pa)
%     .T_c     - Chamber temperature (K)
%     .M_mol   - Molar mass of combustion gas (kg/mol)
%     .gamma   - Specific heat ratio
%     .mu      - Dynamic viscosity (Pa.s)
%     .Pr      - Prandtl number
%     .cp_g    - Gas specific heat (J/kgK)
%
%   Returns:
%     h_g - Nx1 vector of local heat transfer coefficients (W/m2K)

   scale = 10;

   radius = (centroids(:, 2).^2 + centroids(:, 3).^2).^(1/2);

   h_g = scale*(radius.^(-1));

end